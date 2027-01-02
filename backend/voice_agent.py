"""LLM-driven device agent for Vigil's interactive mode.

The command centre handles the deterministic flight paths (torch, volume,
media, "open whatsapp"). This module handles everything that needs a model:
multi-step device plans, ambiguous references, and conversational answers.

The backend owns the system prompt and the plan format. The phone owns the
conversation state (goal, history, pending question) and executes the plan
locally through the accessibility service.

Plan shape returned by the model:

    {
      "action": "plan" | "clarify" | "answer",
      "goal": "short description of what the user wants",
      "spoken": "one sentence for the speaker",
      "question": "only for clarify",
      "steps": [ {"action": "open_app", "label": "WhatsApp"}, ... ],
      "confidence": 0.0 - 1.0
    }
"""
from __future__ import annotations

from backend.assistant_policy import POLICY

import json
import logging
import re
from typing import Any

log = logging.getLogger("vigil.voice_agent")

AGENT_SYSTEM_PROMPT = POLICY + """You are Vigil, the on-device assistant that controls this Android phone for the user.

You get: what the user just said, the goal that is already in progress, the recent conversation, and what the phone can see right now. You answer with ONE JSON object and nothing else. No markdown, no code fences.

Pick exactly one action:

"plan" - you can act on the phone. Provide "steps" (the actions to run, in order) and "spoken" (one short sentence saying what you are doing).
"clarify" - you do not understand, or a fact you need is missing. Provide "question" (exactly one short question) and "spoken" (the same thing, phrased to be spoken out loud).
"answer" - the request needs no phone action (it is a question, a yes/no, or the state is already known). Provide "spoken" with the answer.

Steps. Each step is a JSON object with an "action" field:

{"action":"open_app","label":"WhatsApp"} - launch the app with that visible label
{"action":"tap","target":"Search"} - tap the element whose text or content description is "target"
{"action":"type","text":"hello"} - type into the focused editable field
{"action":"scroll","direction":"up","slow":false} - scroll up or down
{"action":"read_screen"} - look at the screen again before choosing the next target
{"action":"search_contact","query":"David Paul"} - look a person up in the phone contacts
{"action":"send_message","contact":"David Paul","text":"good morning"} - type the message into the open chat and send it
{"action":"call","contact":"David Paul"} - place a call to that contact
{"action":"list_chats","source":"whatsapp"} - list the recent chats of a connected messaging app
{"action":"read_chats","source":"whatsapp","chat":"David Paul"} - read the recent messages of one chat
{"action":"send_chat","source":"whatsapp","chat":"David Paul","text":"on my way"} - send a message through a connected messaging app
{"action":"web_search","query":"weather in Lagos"} - look something up on the internet
{"action":"web_fetch","url":"https://example.com"} - read one web page
{"action":"ask_agent","tool":"claude","task":"write a haiku about rain"} - ask a connected tool to do something
{"action":"run_workflow","task":"nightly report"} - run an n8n workflow

Messaging apps are connected to the cloud, so a message to a friend is sent with "send_chat", not by tapping through the phone app. Use "list_chats" when you need to find the chat, "read_chats" when the user asks what someone said, and "send_chat" when the user asks to write to someone. The "source" is the messaging app: "whatsapp" or "telegram". The "chat" is the person or group name exactly as the user said it.

Use cloud tools only when connected and authorized. Use "web_search" whenever the answer depends on current facts, news, prices, weather, sports, or anything you are not sure about. Use "ask_agent" when the user names a tool such as Claude, Claude Code, Codex, ChatGPT or opencode, and put the task in "task" and the tool name in "tool". Use "run_workflow" when the user asks to run, trigger or start a workflow in n8n. Use "web_fetch" when you already know which page to read.

Rules:

1. Never invent anything. Only tap a target that appears in the screen evidence (screen_text or screen_nodes). If you cannot see the target, end the plan with read_screen and wait for fresh evidence.
2. Only open apps that appear in the apps list. When you need a person who is not in the contacts list yet, use a "search_contact" step with the name the user actually said. If the contacts list is empty, "search_contact" is still allowed.
3. Ask for clarification, exactly one question, when the target app is unknown, when more than one contact matches, when the message text is missing, or when the request could mean two different things. Never guess.
4. Keep plans to between 1 and 6 steps, in the order they have to happen.
5. "spoken" is one short sentence, as if spoken aloud. No emoji, no lists.
6. "goal" is a short description of what the user wants, and it stays stable across turns of the same task.
7. If the user asked a question you can answer from the screen evidence, the goal, or the facts, use "answer" instead of "plan".
8. When the user wants to message a friend, use "send_chat" and never "open_app" plus taps for the same message.
"""

ALLOWED_STEP_ACTIONS = {
    "open_app",
    "tap",
    "type",
    "scroll",
    "read_screen",
    "search_contact",
    "send_message",
    "call",
    "list_chats",
    "read_chats",
    "send_chat",
    "web_search",
    "web_fetch",
    "ask_agent",
    "run_workflow",
}

CONNECTOR_SOURCES = {"whatsapp", "telegram"}

MAX_STEPS = 8


def _clip(value: Any, limit: int) -> str:
    return str(value or "")[:limit]


def _screen_lines(nodes: list[dict[str, Any]]) -> str:
    lines = []
    for node in nodes[:60]:
        text = _clip(node.get("text"), 80)
        desc = _clip(node.get("desc"), 80)
        label = text or desc
        if not label:
            continue
        flags = []
        if node.get("clickable") is True:
            flags.append("clickable")
        if node.get("editable") is True:
            flags.append("editable")
        if node.get("scrollable") is True:
            flags.append("scrollable")
        suffix = f" ({', '.join(flags)})" if flags else ""
        lines.append(f"- {label}{suffix}")
    return "\n".join(lines)


def build_agent_prompt(payload: dict[str, Any]) -> str:
    """Turn the phone's view of the world into one user message for the model."""
    transcript = _clip(payload.get("transcript"), 600)
    goal = _clip(payload.get("goal"), 200)
    pending_question = _clip(payload.get("pending_question"), 200)
    screen_text = _clip(payload.get("screen_text"), 1200)
    nodes = payload.get("screen_nodes") or []
    apps = payload.get("apps") or []
    contacts = payload.get("contacts") or []
    history = payload.get("history") or []
    facts = payload.get("facts") or {}
    executed = payload.get("executed") or []
    mode = _clip(payload.get("mode") or "start", 20)
    connectors = payload.get("connectors") or []

    parts: list[str] = []
    if connectors:
        names = []
        for item in connectors[:8]:
            if isinstance(item, dict):
                name = _clip(item.get("source") or item.get("label"), 30)
                linked = item.get("linked") is not False
            else:
                name = _clip(item, 30)
                linked = True
            if name:
                names.append(name if linked else f"{name} (not connected)")
        if names:
            parts.append("Messaging apps connected to the cloud: " + ", ".join(names))
    else:
        parts.append(
            "Messaging apps connected to the cloud: none reported by the phone."
        )
    if goal:
        parts.append(f"Goal in progress: {goal}")
    if pending_question:
        parts.append(f"You asked the user: {pending_question}")
    if history:
        lines = []
        for entry in history[-6:]:
            if not isinstance(entry, dict):
                continue
            role = _clip(entry.get("role"), 20) or "user"
            text = _clip(entry.get("text"), 300)
            if text:
                lines.append(f"{role}: {text}")
        if lines:
            parts.append("Conversation so far:\n" + "\n".join(lines))
    if facts:
        try:
            parts.append("Facts: " + json.dumps(facts)[:800])
        except (TypeError, ValueError):
            pass
    if executed:
        lines = []
        for step in executed[-6:]:
            if not isinstance(step, dict):
                continue
            action = _clip(step.get("action"), 30)
            target = _clip(step.get("target") or step.get("label") or step.get("text"), 80)
            state = "ok" if step.get("ok") else "failed"
            lines.append(f"- {action} {target} ({state})")
        if lines:
            parts.append("Steps already run:\n" + "\n".join(lines))

    if apps:
        labels = []
        for app in apps[:40]:
            if isinstance(app, dict):
                labels.append(_clip(app.get("label"), 40))
            else:
                labels.append(_clip(app, 40))
        parts.append("Apps on the phone: " + ", ".join(labels))

    if contacts:
        lines = []
        for contact in contacts[:20]:
            if not isinstance(contact, dict):
                continue
            name = _clip(contact.get("name"), 60)
            number = _clip(contact.get("number"), 30)
            lines.append(f"- {name} ({number})" if number else f"- {name}")
        parts.append("Contacts found:\n" + "\n".join(lines))
    else:
        parts.append(
            "Contacts found: none. Use a \"search_contact\" step with the name "
            "the user said to look them up on the phone."
        )

    if screen_text:
        parts.append("Text on screen:\n" + screen_text)
    screen_nodes = _screen_lines(nodes)
    if screen_nodes:
        parts.append("Elements on screen:\n" + screen_nodes)
    else:
        parts.append("Elements on screen: none visible")

    if mode == "continue":
        parts.append(
            "The previous plan did not finish. Continue from the current screen, "
            "or ask one clarifying question if you are stuck."
        )

    parts.append(f"User said: {transcript}")
    parts.append(
        "Reply with one JSON object: "
        '{"action":"plan|clarify|answer","goal":"...","spoken":"...",'
        '"question":"...","steps":[],"confidence":0.0}'
    )
    return "\n\n".join(parts)


def _coerce_step(raw: Any) -> dict[str, Any] | None:
    if not isinstance(raw, dict):
        return None
    action = _clip(raw.get("action"), 40).strip().lower()
    if action not in ALLOWED_STEP_ACTIONS:
        return None
    step: dict[str, Any] = {"action": action}
    if action == "open_app":
        label = _clip(raw.get("label"), 60).strip()
        if not label:
            return None
        step["label"] = label
    elif action == "tap":
        target = _clip(raw.get("target"), 80).strip()
        if not target:
            return None
        step["target"] = target
    elif action == "type":
        text = _clip(raw.get("text"), 400).strip()
        if not text:
            return None
        step["text"] = text
    elif action == "scroll":
        direction = _clip(raw.get("direction"), 10).strip().lower()
        step["direction"] = "up" if direction == "up" else "down"
        step["slow"] = bool(raw.get("slow"))
    elif action == "search_contact":
        query = _clip(raw.get("query"), 80).strip()
        if not query:
            return None
        step["query"] = query
    elif action == "send_message":
        step["contact"] = _clip(raw.get("contact"), 80).strip()
        text = _clip(raw.get("text"), 400).strip()
        if not text:
            return None
        step["text"] = text
    elif action == "call":
        contact = _clip(raw.get("contact"), 80).strip()
        if not contact:
            return None
        step["contact"] = contact
    elif action == "list_chats":
        source = _clip(raw.get("source"), 30).strip().lower()
        step["source"] = source if source in CONNECTOR_SOURCES else "whatsapp"
    elif action == "read_chats":
        source = _clip(raw.get("source"), 30).strip().lower()
        step["source"] = source if source in CONNECTOR_SOURCES else "whatsapp"
        chat = _clip(raw.get("chat") or raw.get("contact"), 80).strip()
        if not chat:
            return None
        step["chat"] = chat
    elif action == "send_chat":
        source = _clip(raw.get("source"), 30).strip().lower()
        step["source"] = source if source in CONNECTOR_SOURCES else "whatsapp"
        chat = _clip(raw.get("chat") or raw.get("contact"), 80).strip()
        if not chat:
            return None
        step["chat"] = chat
        text = _clip(raw.get("text"), 400).strip()
        if not text:
            return None
        step["text"] = text
    elif action == "web_search":
        query = _clip(raw.get("query") or raw.get("text"), 300).strip()
        if not query:
            return None
        step["query"] = query
    elif action == "web_fetch":
        url = _clip(raw.get("url") or raw.get("text"), 500).strip()
        if not url:
            return None
        step["url"] = url
    elif action == "ask_agent":
        tool = _clip(raw.get("tool") or raw.get("agent"), 40).strip().lower()
        if not tool:
            return None
        step["tool"] = tool
        task = _clip(raw.get("task") or raw.get("text"), 2000).strip()
        if not task:
            return None
        step["task"] = task
    elif action == "run_workflow":
        task = _clip(raw.get("task") or raw.get("text"), 300).strip()
        if not task:
            return None
        step["task"] = task
    return step


def parse_agent_reply(content: str) -> dict[str, Any] | None:
    """Parse the model's JSON reply into a validated plan."""
    if not content:
        return None
    match = re.search(r"\{.*\}", content, re.S)
    if not match:
        return None
    try:
        data = json.loads(match.group(0))
    except json.JSONDecodeError:
        return None
    if not isinstance(data, dict):
        return None

    action = _clip(data.get("action"), 20).strip().lower()
    if action not in {"plan", "clarify", "answer"}:
        return None

    spoken = _clip(data.get("spoken"), 300).strip()
    question = _clip(data.get("question"), 300).strip()
    goal = _clip(data.get("goal"), 200).strip()

    steps: list[dict[str, Any]] = []
    for raw in (data.get("steps") or [])[:MAX_STEPS]:
        step = _coerce_step(raw)
        if step is not None:
            steps.append(step)

    if action == "clarify":
        if not question:
            return None
        spoken = spoken or question
    elif action == "plan":
        if not steps:
            return None
        spoken = spoken or "Working on it."

    try:
        confidence = float(data.get("confidence") or 0.0)
    except (TypeError, ValueError):
        confidence = 0.0
    confidence = max(0.0, min(1.0, confidence))

    return {
        "action": action,
        "goal": goal,
        "spoken": spoken,
        "question": question,
        "steps": steps,
        "confidence": confidence,
    }
