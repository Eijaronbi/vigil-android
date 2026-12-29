// MV3 service workers have no localStorage or window.speechSynthesis.
let waConnected = false;
let authToken = "";
let cachedBackend = "http://localhost:8000";
let autoSendReplies = false;
let importanceThreshold = 6;
let speechQueue = [];
let isSpeaking = false;

function normalizeBackend(value) {
  try {
    const url = new URL(String(value || "").trim());
    if (url.protocol !== "http:" && url.protocol !== "https:") return "";
    if (url.username || url.password) return "";
    return url.origin + url.pathname.replace(/\/+$/, "");
  } catch (_) {
    return "";
  }
}

function loadConfig(callback) {
  chrome.storage.local.get(
    ["vigil_backend", "vigil_token", "vigil_auto_reply"],
    function (res) {
      cachedBackend = normalizeBackend(res.vigil_backend) || cachedBackend;
      authToken = String(res.vigil_token || "").trim();
      autoSendReplies = res.vigil_auto_reply === true;
      if (callback) callback();
    }
  );
}

function authHeaders() {
  return {
    "Authorization": "Bearer " + authToken,
    "Content-Type": "application/json",
  };
}

function readError(response) {
  return response.json()
    .then((data) => data.detail || data.error || ("Request failed (" + response.status + ")"))
    .catch(() => "Request failed (" + response.status + ")");
}

function refreshThreshold() {
  if (!authToken) return Promise.resolve();
  return fetch(cachedBackend + "/api/config", { headers: authHeaders() })
    .then(function (response) {
      if (!response.ok) throw new Error("Config returned " + response.status);
      return response.json();
    })
    .then(function (data) {
      if (Number.isFinite(Number(data.importance_threshold))) {
        importanceThreshold = Number(data.importance_threshold);
      }
    })
    .catch(function (error) {
      console.warn("Vigil: unable to load alert threshold", error);
    });
}

function playNextSpeech() {
  if (isSpeaking || speechQueue.length === 0) return;
  const text = speechQueue.shift();
  isSpeaking = true;
  chrome.tts.speak(text, {
    rate: 0.9,
    onEvent: function (event) {
      if (["end", "error", "cancelled", "interrupted"].includes(event.type)) {
        isSpeaking = false;
        playNextSpeech();
      }
    },
  });
}

function speakNow(text, force) {
  const clean = String(text || "").trim();
  if (!clean) return;
  if (force) {
    chrome.tts.stop();
    isSpeaking = false;
    speechQueue = [clean];
  } else {
    speechQueue.push(clean);
  }
  playNextSpeech();
}

function notify(title, message) {
  chrome.notifications.create({
    type: "basic",
    iconUrl: "icon.png",
    title,
    message,
    priority: 1,
  });
}

function deliverReply(tabId, message, reply) {
  if (!tabId || !reply) return;
  chrome.tabs.sendMessage(tabId, {
    type: "TYPE_MESSAGE",
    text: reply,
    send: autoSendReplies,
    conversation: message.group_name,
  }, function (result) {
    if (chrome.runtime.lastError) {
      console.warn("Vigil: reply could not be delivered", chrome.runtime.lastError.message);
      return;
    }
    if (!result || !result.ok) {
      console.warn("Vigil: reply could not be delivered", result && result.error);
      return;
    }
    if (!autoSendReplies) {
      notify("Vigil drafted a reply", "Review the reply in WhatsApp before sending it.");
    }
  });
}

function ingestMessage(message, tabId) {
  return fetch(cachedBackend + "/api/sources/whatsapp/message", {
    method: "POST",
    headers: authHeaders(),
    body: JSON.stringify(message),
  })
    .then(function (response) {
      if (!response.ok) {
        return readError(response).then(function (detail) { throw new Error(detail); });
      }
      return response.json();
    })
    .then(function (data) {
      if (!data || data.ok !== true) {
        throw new Error((data && data.error) || "Backend rejected the message");
      }
      if (Number(data.score) >= importanceThreshold) {
        speakNow(
          "Important WhatsApp message from " + message.sender + " in " + message.group_name + ". " + message.text,
          false
        );
      }
      if (data.reply) deliverReply(tabId, message, data.reply);
      return data;
    });
}

function ingestMessages(messages, tabId) {
  if (!authToken) {
    notify("Vigil configuration required", "Add your auth token in the extension popup before monitoring messages.");
    return Promise.reject(new Error("Auth token is required"));
  }
  const safeMessages = Array.isArray(messages) ? messages.filter(function (message) {
    return message && message.source === "whatsapp" && String(message.text || "").trim();
  }) : [];
  return safeMessages.reduce(function (chain, message) {
    return chain.then(function () { return ingestMessage(message, tabId); });
  }, Promise.resolve());
}

chrome.alarms.create("vigil-keepalive", { periodInMinutes: 5 });
chrome.alarms.onAlarm.addListener(function (alarm) {
  if (alarm.name === "vigil-keepalive") {
    loadConfig(refreshThreshold);
  }
});

chrome.runtime.onMessage.addListener(function (request, sender, sendResponse) {
  if (request.type === "NEW_MESSAGES") {
    ingestMessages(request.messages, sender.tab && sender.tab.id)
      .then(function () { sendResponse({ success: true }); })
      .catch(function (error) {
        console.error("Vigil: ingestion failed", error);
        sendResponse({ success: false, error: error.message });
      });
    return true;
  }

  if (request.type === "WHATSAPP_READY") {
    waConnected = true;
    chrome.action.setBadgeText({ text: "WA" });
    chrome.action.setBadgeBackgroundColor({ color: "#22c55e" });
    sendResponse({ success: true });
  } else if (request.type === "WHATSAPP_CLOSED") {
    waConnected = false;
    chrome.action.setBadgeText({ text: "OFF" });
    chrome.action.setBadgeBackgroundColor({ color: "#707070" });
    sendResponse({ success: true });
  } else if (request.type === "SESSION_EXPIRED") {
    waConnected = false;
    chrome.action.setBadgeText({ text: "QR" });
    chrome.action.setBadgeBackgroundColor({ color: "#f59e0b" });
    notify("Vigil — WhatsApp login required", "Scan the QR code in WhatsApp Web to resume monitoring.");
    sendResponse({ success: true });
  } else if (request.type === "CHECK_MESSAGES") {
    if (!authToken) {
      sendResponse({ success: false, error: "Save an auth token first" });
      return false;
    }
    fetch(cachedBackend + "/api/messages?important=true&limit=5", { headers: authHeaders() })
      .then(function (response) {
        if (!response.ok) return readError(response).then(function (detail) { throw new Error(detail); });
        return response.json();
      })
      .then(function (data) {
        if (!Array.isArray(data) || data.length === 0) {
          speakNow("You have no important messages.", false);
        } else {
          speakNow(data.map(function (message) {
            return message.summary || message.text;
          }).filter(Boolean).join(". "), false);
        }
        sendResponse({ success: true, count: Array.isArray(data) ? data.length : 0 });
      })
      .catch(function (error) { sendResponse({ success: false, error: error.message }); });
    return true;
  } else if (request.type === "SET_CONFIG") {
    const backend = normalizeBackend(request.backend);
    const token = String(request.token || "").trim();
    if (!backend || !token) {
      sendResponse({ success: false, error: "A valid backend URL and auth token are required" });
      return false;
    }
    cachedBackend = backend;
    authToken = token;
    autoSendReplies = request.autoReply === true;
    chrome.storage.local.set({
      vigil_backend: cachedBackend,
      vigil_token: authToken,
      vigil_auto_reply: autoSendReplies,
    }, function () {
      refreshThreshold().finally(function () { sendResponse({ success: true }); });
    });
    return true;
  } else if (request.type === "GET_STATUS") {
    sendResponse({ connected: waConnected, configured: Boolean(authToken), autoReply: autoSendReplies });
  }
  return false;
});

loadConfig(refreshThreshold);
