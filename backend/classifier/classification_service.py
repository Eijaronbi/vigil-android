from sqlalchemy.orm import Session
from backend.models import Group, Rule, Message, User
from backend.schemas import MessageIn
from backend.classifier.rules import KeywordRule, SenderRule, TopicRule, HybridClassifier
from backend.classifier.llm_scorer import LLMScorer
from backend.config import settings

import logging
logger = logging.getLogger("vigil.classifier")


def build_classifier_for_group(db: Session, group_id: int) -> HybridClassifier:
    rules = db.query(Rule).filter(Rule.group_id == group_id).all()
    classifier_rules = []
    for r in rules:
        if r.rule_type == "keyword":
            keywords = [k.strip() for k in r.value.split(",")]
            classifier_rules.append(KeywordRule(keywords=keywords, priority=r.priority))
        elif r.rule_type == "sender":
            senders = [s.strip() for s in r.value.split(",")]
            classifier_rules.append(SenderRule(priority_senders=senders, priority=r.priority))
        elif r.rule_type == "topic":
            topics = [t.strip() for t in r.value.split(",")]
            classifier_rules.append(TopicRule(topic_descriptions=topics, priority=r.priority))
    return HybridClassifier(rules=classifier_rules)


async def classify_message(db: Session, msg: Message, message_in: MessageIn):
    classifier = build_classifier_for_group(db, msg.group_id or 0)
    rule_result = classifier.classify(message_in)
    # Rules give a fast floor score.
    msg.importance_score = rule_result["score"]

    # Provider chain with real runtime failover: try each in order until one
    # answers. Groq is first because it is the provider that is actually
    # entitled today; GMI returns 402 (no balance) and OpenRouter 401, so
    # putting them first only added dead round trips to every message.
    providers = []
    if settings.groq_api_key:
        providers.append({
            "key": settings.groq_api_key,
            "model": settings.groq_model,
            "url": "https://api.groq.com/openai/v1",
        })
    if settings.gmi_api_key:
        providers.append({
            "key": settings.gmi_api_key,
            "model": settings.gmi_model,
            "url": settings.gmi_base_url,
        })
    if settings.openrouter_api_key:
        providers.append({
            "key": settings.openrouter_api_key,
            "model": settings.openrouter_model,
            "url": settings.openrouter_base_url,
        })
    if settings.openai_api_key:
        providers.append({
            "key": settings.openai_api_key,
            "model": settings.openai_model,
            "url": settings.openai_base_url,
        })

    # Always run the LLM so every message gets a real 0-10 importance score
    # (not just the ones the rules happen to flag). Rules act as a floor, the
    # LLM can raise it; alerts are dispatched below the threshold.
    if providers:
        scorer = LLMScorer(
            api_key=providers[0]["key"],
            model=providers[0]["model"],
            base_url=providers[0]["url"],
        )
        try:
            llm_result = await scorer.score(
                text=message_in.text,
                sender=message_in.sender,
                group_name=message_in.group_name,
                providers=providers,
            )
            msg.importance_score = max(msg.importance_score or 0, int(llm_result.get("score", 0)))
            msg.summary = llm_result.get("summary", "")
        except Exception as exc:
            logger.warning("LLM scoring failed: %s", exc)

    if (msg.importance_score or 0) >= settings.importance_threshold:
        # --- Per-user Telegram alert dispatch ---
        # Look up the owner of the group this message belongs to.
        group = db.query(Group).filter(Group.id == msg.group_id).first()
        user = db.query(User).filter(User.id == group.user_id).first() if group else None

        # Use per-user bot token if available; fall back to global env config.
        bot_token = (user.telegram_bot_token if user else None) or settings.telegram_bot_token
        chat_id = (user.telegram_chat_id if user else None) or settings.telegram_chat_id

        if bot_token and chat_id:
            from backend.dispatcher.telegram import TelegramDispatcher
            dispatcher = TelegramDispatcher(bot_token=bot_token, chat_id=chat_id)
            msg.notified = False
            try:
                msg.notified = await dispatcher.send_alert(
                    group_name=message_in.group_name,
                    sender=message_in.sender,
                    text=message_in.text,
                    summary=msg.summary or "",
                    score=float(msg.importance_score or 0),
                )
            except Exception as exc:
                logger.warning("Telegram alert dispatch failed: %s", exc)

        is_priority = group.is_priority if group else False
        user_id = group.user_id if group else 1

        from backend.websocket_manager import ws_manager
        alert_type = "priority_alert" if is_priority else "alert"
        try:
            await ws_manager.broadcast({
                "type": alert_type,
                "group": message_in.group_name,
                "sender": message_in.sender,
                "summary": msg.summary,
                "score": msg.importance_score,
            }, user_id)
        except Exception as exc:
            logger.warning("WebSocket broadcast failed: %s", exc)

        # On-chain attestation (non-blocking, best-effort).
        try:
            from backend.onchain import onchain_client
            result = onchain_client.commit_batch([{
                "source": message_in.source,
                "sender": message_in.sender,
                "text": message_in.text,
                "timestamp": int(msg.timestamp.timestamp()),
            }])
            if result:
                logger.info("On-chain commit: tx=%s root=%s",
                            result.get("tx_hash"), result.get("merkle_root"))
        except Exception as exc:
            logger.debug("On-chain commit skipped: %s", exc)

    db.commit()
