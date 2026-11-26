document.addEventListener("DOMContentLoaded", function () {
  const dot = document.getElementById("status-dot");
  const statusText = document.getElementById("status-text");
  const alertsDiv = document.getElementById("alerts");
  const backendInput = document.getElementById("backend-url");
  const tokenInput = document.getElementById("auth-token");
  const autoReplyInput = document.getElementById("auto-reply");
  const savedMsg = document.getElementById("saved");

  function showMessage(message, isError) {
    savedMsg.textContent = message;
    savedMsg.className = isError ? "saved error" : "saved";
  }

  function normalizeBackend(value) {
    try {
      const url = new URL(value.trim());
      if (url.protocol !== "http:" && url.protocol !== "https:") return null;
      if (url.username || url.password) return null;
      return {
        backend: url.origin + url.pathname.replace(/\/+$/, ""),
        permission: url.origin + "/*",
      };
    } catch (_) {
      return null;
    }
  }

  function requestHostAccess(pattern, callback) {
    chrome.permissions.contains({ origins: [pattern] }, function (granted) {
      if (granted) {
        callback(true);
        return;
      }
      chrome.permissions.request({ origins: [pattern] }, function (approved) {
        callback(Boolean(approved));
      });
    });
  }

  function renderMessages(data) {
    alertsDiv.replaceChildren();
    if (!Array.isArray(data) || data.length === 0) {
      const empty = document.createElement("div");
      empty.className = "alert";
      empty.style.color = "#666";
      empty.textContent = "No recent messages";
      alertsDiv.appendChild(empty);
      return;
    }
    data.slice(0, 5).forEach(function (message) {
      const div = document.createElement("div");
      div.className = "alert";
      div.textContent = String(message.summary || message.text || "Message unavailable").slice(0, 200);
      alertsDiv.appendChild(div);
    });
  }

  function refreshStatus(backend, token) {
    if (!backend || !token) {
      dot.className = "dot offline";
      statusText.textContent = "Configuration required";
      return;
    }
    fetch(backend + "/api/messages?limit=5", {
      headers: { "Authorization": "Bearer " + token },
    })
      .then(function (response) {
        if (!response.ok) throw new Error(response.status === 401 ? "Auth failed (401)" : "Backend returned " + response.status);
        return response.json();
      })
      .then(function (data) {
        renderMessages(data);
        chrome.runtime.sendMessage({ type: "GET_STATUS" }, function (state) {
          dot.className = "dot online";
          statusText.textContent = state && state.connected
            ? "Backend connected · WhatsApp ready"
            : "Backend connected · Open WhatsApp Web";
        });
      })
      .catch(function (error) {
        dot.className = "dot offline";
        statusText.textContent = error.message || "Disconnected";
      });
  }

  chrome.storage.local.get(
    ["vigil_backend", "vigil_token", "vigil_auto_reply"],
    function (res) {
      const backend = res.vigil_backend || "http://localhost:8002";
      const token = res.vigil_token || "";
      backendInput.value = backend;
      tokenInput.value = token;
      autoReplyInput.checked = res.vigil_auto_reply === true;
      refreshStatus(backend, token);
    }
  );

  document.getElementById("save-config").addEventListener("click", function () {
    const parsed = normalizeBackend(backendInput.value);
    const token = tokenInput.value.trim();
    if (!parsed) {
      showMessage("Enter a valid HTTP(S) backend URL", true);
      return;
    }
    if (!token) {
      showMessage("Auth token is required", true);
      return;
    }

    showMessage("Requesting backend access…", false);
    requestHostAccess(parsed.permission, function (granted) {
      if (!granted) {
        showMessage("Backend access was not granted", true);
        return;
      }
      chrome.runtime.sendMessage({
        type: "SET_CONFIG",
        backend: parsed.backend,
        token,
        autoReply: autoReplyInput.checked,
      }, function (result) {
        if (chrome.runtime.lastError || !result || !result.success) {
          showMessage((result && result.error) || "Could not save config", true);
          return;
        }
        backendInput.value = parsed.backend;
        showMessage("Saved", false);
        refreshStatus(parsed.backend, token);
      });
    });
  });

  document.getElementById("check-now").addEventListener("click", function () {
    showMessage("Checking…", false);
    chrome.runtime.sendMessage({ type: "CHECK_MESSAGES" }, function (result) {
      if (chrome.runtime.lastError || !result || !result.success) {
        showMessage((result && result.error) || "Check failed", true);
        return;
      }
      showMessage(result.count + " important message(s)", false);
    });
  });
});
