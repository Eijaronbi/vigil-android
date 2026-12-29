package com.vigil.vigil_app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Intent
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import kotlin.math.max
import kotlin.math.min

class VigilAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        serviceInfo = serviceInfo.apply {
            eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
                AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED or
                AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED or
                AccessibilityEvent.TYPE_VIEW_CLICKED
            feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            notificationTimeout = 100
            flags = AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS or
                AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        val text = event.text?.firstOrNull()?.takeIf { it.isNotBlank() }?.toString()
            ?: event.source?.let { node -> collectText(node).takeIf { it.isNotBlank() } }
        if (!text.isNullOrBlank()) {
            lastScreenText = text.take(MAX_TEXT_CHARS)
        }
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            lastWindowTitle = event.className?.toString()
            refreshTree()
        }
    }

    override fun onInterrupt() {}

    private fun collectText(node: AccessibilityNodeInfo, depth: Int = 0): String {
        if (depth > MAX_DEPTH) return ""
        val sb = StringBuilder()
        node.text?.toString()?.takeIf { it.isNotBlank() }?.let { sb.append(it).append(' ') }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            sb.append(collectText(child, depth + 1))
            child.recycle()
        }
        return sb.toString().trim()
    }

    private fun collectNodes(node: AccessibilityNodeInfo, depth: Int = 0, sink: MutableList<Map<String, Any>>) {
        if (depth > MAX_DEPTH || sink.size >= MAX_NODES) return
        val text = node.text?.toString()?.trim().orEmpty()
        val desc = node.contentDescription?.toString()?.trim().orEmpty()
        if (text.isNotEmpty() || desc.isNotEmpty() || node.isClickable || node.isEditable) {
            val rect = Rect()
            node.getBoundsInScreen(rect)
            sink.add(
                mapOf(
                    "id" to sink.size,
                    "text" to text.take(120),
                    "desc" to desc.take(120),
                    "class" to (node.className?.toString() ?: ""),
                    "clickable" to node.isClickable,
                    "editable" to node.isEditable,
                    "scrollable" to node.isScrollable,
                    "bounds" to listOf(rect.left, rect.top, rect.right, rect.bottom)
                )
            )
        }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            collectNodes(child, depth + 1, sink)
            child.recycle()
        }
    }

    private fun refreshTree() {
        val root = rootInActiveWindow ?: return
        val sink = mutableListOf<Map<String, Any>>()
        collectNodes(root, 0, sink)
        lastNodes = sink
    }

    companion object {
        private const val MAX_TEXT_CHARS = 512
        private const val MAX_DEPTH = 8
        private const val MAX_NODES = 80
        private const val SLOW_SCROLL_STEPS = 6
        private const val SLOW_SCROLL_DELAY_MS = 320L

        @Volatile
        var lastScreenText: String? = null
            private set

        @Volatile
        var lastWindowTitle: String? = null
            private set

        @Volatile
        var lastNodes: List<Map<String, Any>> = emptyList()
            private set

        @Volatile
        var agentSessionActive: Boolean = false
            private set

        @Volatile
        var instance: VigilAccessibilityService? = null
            private set

        fun startAgentSession() {
            agentSessionActive = true
        }

        fun stopAgentSession() {
            agentSessionActive = false
        }

        fun readScreen(): String? = lastScreenText

        fun nodes(): List<Map<String, Any>> = lastNodes

        /**
         * Fresh snapshot of what is on screen right now: the visible text, the
         * interactive elements, and the package in the foreground. Used by the
         * LLM agent loop so a plan is written against the screen as it is now,
         * not against whatever was last cached.
         */
        fun observe(): Map<String, Any> {
            val service = instance
            val root = service?.rootInActiveWindow
            if (service == null || root == null) {
                return mapOf(
                    "text" to (lastScreenText ?: ""),
                    "nodes" to lastNodes,
                    "package" to ""
                )
            }
            val sink = mutableListOf<Map<String, Any>>()
            service.collectNodes(root, 0, sink)
            val text = service.collectText(root)
            val pkg = root.packageName?.toString() ?: ""
            lastNodes = sink
            if (text.isNotBlank()) {
                lastScreenText = text.take(MAX_TEXT_CHARS)
            }
            return mapOf(
                "text" to text.take(MAX_TEXT_CHARS),
                "nodes" to sink,
                "package" to pkg
            )
        }

        fun openApp(label: String): Boolean {
            val service = instance ?: return false
            val ctx = service.applicationContext ?: return false
            val intent = VigilDeviceCapabilities.launchIntentByLabel(ctx, label) ?: return false
            return try {
                service.startActivity(intent)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun tapText(query: String): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.rootInActiveWindow ?: return false
            val target = findMatching(root, query) ?: return false
            val clicked = target.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            target.recycle()
            return clicked
        }

        fun typeText(text: String): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.rootInActiveWindow ?: return false
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            val target = focused ?: findEditable(root)
            if (target == null) return false
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            val done = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            target.recycle()
            return done
        }

        fun scroll(direction: String, slow: Boolean): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.rootInActiveWindow ?: return false
            val scrollable = findScrollable(root) ?: return false
            val action = if (direction == "up") {
                AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
            } else {
                AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
            }
            var moved = false
            if (slow) {
                for (i in 0 until SLOW_SCROLL_STEPS) {
                    moved = scrollable.performAction(action) || moved
                    SystemClock.sleep(SLOW_SCROLL_DELAY_MS)
                }
            } else {
                moved = scrollable.performAction(action)
            }
            scrollable.recycle()
            return moved
        }

        /**
         * Types the message into the focused editable field and then presses the
         * send button of the chat that is currently open.
         */
        fun sendMessage(text: String): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.rootInActiveWindow ?: return false
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            val target = focused ?: findEditable(root)
            if (target == null) return false
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            val typed = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            target.recycle()
            if (!typed) return false
            val sendRoot = service.rootInActiveWindow ?: return false
            val send = findMatching(sendRoot, "send") ?: findMatching(sendRoot, "Send message")
            if (send == null) return false
            val sent = send.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            send.recycle()
            return sent
        }

        private fun findMatching(root: AccessibilityNodeInfo, query: String): AccessibilityNodeInfo? {
            val tokens = query.lowercase().split(Regex("[^a-z0-9]+")).filter { it.length > 2 }
            var best: AccessibilityNodeInfo? = null
            var bestScore = 0.0
            fun walk(node: AccessibilityNodeInfo, depth: Int) {
                if (depth > MAX_DEPTH) return
                val text = (node.text?.toString() ?: "") + " " + (node.contentDescription?.toString() ?: "")
                val lower = text.lowercase()
                var score = 0.0
                if (lower.contains(query.lowercase())) score += 1.0
                tokens.forEach { token -> if (lower.contains(token)) score += 0.4 }
                if (node.isClickable && score > 0) score += 0.2
                if (score > bestScore) {
                    best?.recycle()
                    best = AccessibilityNodeInfo.obtain(node)
                    bestScore = score
                }
                for (i in 0 until node.childCount) {
                    val child = node.getChild(i) ?: continue
                    walk(child, depth + 1)
                    child.recycle()
                }
            }
            walk(root, 0)
            return if (bestScore >= 0.4) best else null
        }

        private fun findEditable(root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
            if (root.isEditable) return AccessibilityNodeInfo.obtain(root)
            for (i in 0 until root.childCount) {
                val child = root.getChild(i) ?: continue
                val found = findEditable(child)
                child.recycle()
                if (found != null) return found
            }
            return null
        }

        private fun findScrollable(root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
            if (root.isScrollable) return AccessibilityNodeInfo.obtain(root)
            for (i in 0 until root.childCount) {
                val child = root.getChild(i) ?: continue
                val found = findScrollable(child)
                child.recycle()
                if (found != null) return found
            }
            return null
        }
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        agentSessionActive = false
        return super.onUnbind(intent)
    }
}
