const MESSAGE_BODY_SELECTOR = [
  '[data-testid="conversation-panel-message-body"]',
  '[data-testid="msg-container"] .selectable-text.copyable-text',
  'div[data-id] .selectable-text.copyable-text',
].join(", ");

const seenMessageIds = new Set();
const seenMessageOrder = [];
let activeConversation = "";
let conversationSettlingUntil = 0;
let keepaliveInterval = null;
let qrCheckInterval = null;
let readySent = false;
let qrReported = false;

function getMessageContainer(el) {
  return el.closest(
    '[data-testid="conversation-panel-message"], [data-testid="msg-container"], div[data-id]'
  );
}

function rememberMessage(id) {
  if (!id || seenMessageIds.has(id)) return;
  seenMessageIds.add(id);
  seenMessageOrder.push(id);
  if (seenMessageOrder.length > 2000) {
    seenMessageIds.delete(seenMessageOrder.shift());
  }
}

function getGroupName() {
  const selectors = [
    '[data-testid="conversation-info-header"] [title]',
    'header [data-testid="conversation-title"]',
    'header span[title]',
    '[data-testid="conversation-info-header"] h1',
  ];
  for (const selector of selectors) {
    const el = document.querySelector(selector);
    const value = el && (el.getAttribute("title") || el.textContent || "").trim();
    if (value) return value;
  }
  return "";
}

function isOutgoing(el) {
  const container = getMessageContainer(el);
  if (!container) return false;
  const testId = container.getAttribute("data-testid") || "";
  return container.classList.contains("message-out") || testId === "msg-out";
}

function getSender(el, groupName) {
  const container = getMessageContainer(el);
  const senderEl = container && container.querySelector(
    '[data-testid="conversation-participant-name"], [data-testid="author"], span[aria-label][dir="auto"]'
  );
  const sender = senderEl && (senderEl.getAttribute("aria-label") || senderEl.textContent || "").trim();
  return sender || groupName;
}

function getMessageKey(el, groupName) {
  const container = getMessageContainer(el);
  const id = container && (container.getAttribute("data-id") || container.getAttribute("data-message-id"));
  if (id) return id;
  const metadata = container && container.querySelector("[data-pre-plain-text]");
  const prefix = metadata ? metadata.getAttribute("data-pre-plain-text") : "";
  return [groupName, prefix, el.textContent.trim()].join("|");
}

function messageElements() {
  return Array.from(document.querySelectorAll(MESSAGE_BODY_SELECTOR));
}

function markExistingMessages(groupName) {
  messageElements().forEach((el) => rememberMessage(getMessageKey(el, groupName)));
}

function extractMessages() {
  const groupName = getGroupName();
  if (!groupName) return [];

  if (groupName !== activeConversation) {
    activeConversation = groupName;
    conversationSettlingUntil = Date.now() + 2000;
    markExistingMessages(groupName);
    return [];
  }

  if (Date.now() < conversationSettlingUntil) {
    markExistingMessages(groupName);
    return [];
  }

  const messages = [];
  for (const el of messageElements()) {
    const text = el.textContent.trim();
    const messageId = getMessageKey(el, groupName);
    if (!text || !messageId || seenMessageIds.has(messageId)) continue;
    rememberMessage(messageId);
    if (isOutgoing(el)) continue;

    messages.push({
      source: "whatsapp",
      group_name: groupName,
      sender: getSender(el, groupName),
      text,
      message_id: messageId,
      timestamp: new Date().toISOString(),
    });
  }
  return messages;
}

function reportNewMessages() {
  const messages = extractMessages();
  if (messages.length > 0) {
    chrome.runtime.sendMessage({ type: "NEW_MESSAGES", messages });
  }
}

function getComposeBox() {
  return document.querySelector(
    'div[contenteditable="true"][data-testid="conversation-compose-box-input"], footer div[contenteditable="true"][role="textbox"]'
  );
}

function setComposeText(box, text) {
  if (!box) return false;
  box.focus();
  const selection = window.getSelection();
  const range = document.createRange();
  range.selectNodeContents(box);
  selection.removeAllRanges();
  selection.addRange(range);

  let inserted = false;
  try {
    inserted = document.execCommand("insertText", false, text);
  } catch (_) {}
  if (!inserted) {
    box.textContent = text;
    box.dispatchEvent(new InputEvent("input", {
      bubbles: true,
      data: text,
      inputType: "insertText",
    }));
  }
  return box.textContent.trim() === text.trim();
}

function clickSend() {
  const target = document.querySelector(
    '[data-testid="compose-btn-send"], button[aria-label="Send"], span[data-icon="send"]'
  );
  const button = target && (target.closest("button, [role=button]") || target);
  if (!button) return false;
  button.click();
  return true;
}

function typeReply(text, shouldSend, expectedConversation) {
  if (expectedConversation && getGroupName() !== expectedConversation) {
    return { ok: false, error: "conversation changed before reply was ready" };
  }
  const box = getComposeBox();
  if (!box) return { ok: false, error: "compose box not found" };
  if (!setComposeText(box, text)) return { ok: false, error: "failed to set reply text" };
  if (!shouldSend) return { ok: true, drafted: true };
  const sent = clickSend();
  return { ok: sent, drafted: false, error: sent ? null : "send button not found" };
}

function startKeepalive() {
  if (keepaliveInterval) clearInterval(keepaliveInterval);
  keepaliveInterval = setInterval(reportNewMessages, 60000);
}

function hasQrCode() {
  return Boolean(
    document.querySelector('[data-testid="qrcode"]') ||
    (document.querySelector("canvas") && document.body.innerText.includes("Scan this QR code"))
  );
}

function startQrDetection() {
  if (qrCheckInterval) clearInterval(qrCheckInterval);
  qrCheckInterval = setInterval(function () {
    if (hasQrCode()) {
      if (!qrReported) chrome.runtime.sendMessage({ type: "SESSION_EXPIRED" });
      qrReported = true;
      readySent = false;
      return;
    }
    qrReported = false;
    if (!readySent && (document.querySelector('[data-testid="chat-list"]') || getGroupName())) {
      readySent = true;
      chrome.runtime.sendMessage({ type: "WHATSAPP_READY" });
    }
  }, 5000);
}

const observer = new MutationObserver(reportNewMessages);

chrome.runtime.onMessage.addListener(function (request, sender, sendResponse) {
  if (request.type === "TYPE_MESSAGE") {
    sendResponse(typeReply(request.text, Boolean(request.send), request.conversation));
  }
  return false;
});

function init() {
  observer.observe(document.body, { childList: true, subtree: true });
  activeConversation = getGroupName();
  if (activeConversation) markExistingMessages(activeConversation);
  startKeepalive();
  startQrDetection();
  if (hasQrCode()) {
    qrReported = true;
    chrome.runtime.sendMessage({ type: "SESSION_EXPIRED" });
  } else if (document.querySelector('[data-testid="chat-list"]') || activeConversation) {
    readySent = true;
    chrome.runtime.sendMessage({ type: "WHATSAPP_READY" });
  }
}

window.addEventListener("beforeunload", function () {
  chrome.runtime.sendMessage({ type: "WHATSAPP_CLOSED" });
});

init();
