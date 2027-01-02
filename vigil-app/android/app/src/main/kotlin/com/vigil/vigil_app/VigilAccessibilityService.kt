package com.vigil.vigil_app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Intent
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityNodeInfo
import kotlin.math.max
import kotlin.math.min

class VigilAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        speedReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == ACTION_SET_SPEED) {
                    val m = intent.getIntExtra(EXTRA_MULTIPLIER, DEFAULT_SWIPE_MULTIPLIER)
                    setSwipeMultiplier(m)
                    showSpeedOnOverlay()
                }
            }
        }
        runCatching { registerReceiver(speedReceiver, IntentFilter(ACTION_SET_SPEED)) }

        serviceInfo = serviceInfo.apply {
            eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
            feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            notificationTimeout = 100
            flags = AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS or
                AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        }
    }

    // Never cache unsolicited event text, notifications or previous windows.
    override fun onAccessibilityEvent(event: AccessibilityEvent) = Unit

    override fun onInterrupt() = stopAgentSession()

    private val sensitive = Regex(
        """(?i)\b(pin|passcode|password|otp|one.time (code|password)|biometric|fingerprint|verification code|confirm payment|pay now|transfer money)\b"""
    )

    // Fail closed on incomplete scans. Inspect field metadata before any text.
    private fun safeRoot(navigation: Boolean = false): AccessibilityNodeInfo? {
        // Only the reviewed navigation path may use the new window capability.
        // Never expose a third-party tree to an unconstrained planner.
        if (!navigation || !agentSessionActive) return null
        if (getSystemService(android.app.KeyguardManager::class.java)?.isDeviceLocked != false) return null
        val root = rootInActiveWindow ?: return null
        if (root.packageName?.toString() != "com.facebook.katana") return null
        var remaining = 512
        fun safe(node: AccessibilityNodeInfo, depth: Int): Boolean {
            remaining -= 1
            if (remaining < 0 || depth > 24 || node.isPassword) return false
            if (sensitive.containsMatchIn(node.contentDescription ?: "")) return false
            if (!node.isEditable && sensitive.containsMatchIn(node.text ?: "")) return false
            for (i in 0 until node.childCount) {
                val child = node.getChild(i) ?: return false
                val allowed = safe(child, depth + 1)
                child.recycle()
                if (!allowed) return false
            }
            return true
        }
        return root.takeIf { safe(it, 0) }
    }

    private fun collectText(node: AccessibilityNodeInfo, depth: Int = 0): String {
        if (depth > MAX_DEPTH || node.isPassword || node.isEditable) return ""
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
        if (node.isPassword || node.isEditable || depth > MAX_DEPTH || sink.size >= MAX_NODES) return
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

    companion object {
        private const val MAX_TEXT_CHARS = 512
        private const val MAX_DEPTH = 8
        private const val MAX_NODES = 80
        private const val SLOW_SCROLL_STEPS = 6
        private const val SLOW_SCROLL_DELAY_MS = 320L
        const val ACTION_SET_SPEED = "com.vigil.vigil_app.SET_SWIPE_SPEED"
        const val EXTRA_MULTIPLIER = "multiplier"
        private const val DEFAULT_SWIPE_MULTIPLIER = 1
        private const val REPEAT_COUNT = 3
        private const val BASE_SWIPE_DURATION_MS = 420L
        private const val BASE_SWIPE_INTERVAL_MS = 900L
        private const val SWIPE_FRACTION = 0.30f
        private const val GESTURE_TIMEOUT_MS = 1200L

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
            if (continuousSwipeRunning) stopContinuousSwipe()
        }

        fun readScreen(): String? = observe()["text"] as? String

        fun nodes(): Any? = observe()["nodes"]

        fun observe(): Map<String, Any> {
            val blocked = mapOf("text" to "", "nodes" to emptyList<Any>(), "package" to "")
            val service = instance ?: return blocked
            val root = service.safeRoot() ?: return blocked
            val sink = mutableListOf<Map<String, Any>>()
            service.collectNodes(root, 0, sink)
            return mapOf(
                "text" to service.collectText(root).take(MAX_TEXT_CHARS),
                "nodes" to sink,
                "package" to (root.packageName?.toString() ?: "")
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

        /** Local-only, exact and unambiguous navigation. Never type or submit. */
        fun navigateFacebook(action: String): Boolean {
            val service = instance ?: return false
            val root = service.safeRoot(navigation = true) ?: return false
            if (action == "up" || action == "down") {
                val target = findScrollable(root) ?: return false
                return target.performAction(if (action == "up")
                    AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD else AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)
            }
            if (action !in setOf("home", "friends", "notifications", "menu", "reels")) return false
            val candidates = mutableListOf<AccessibilityNodeInfo>()
            fun walk(node: AccessibilityNodeInfo, depth: Int) {
                if (depth > 24 || candidates.size > 1) return
                if (node.isVisibleToUser && node.isEnabled && node.isClickable && !node.isEditable &&
                    node.packageName?.toString() == "com.facebook.katana" &&
                    node.contentDescription?.toString()?.trim()?.lowercase() == action) {
                    candidates.add(node)
                }
                for (i in 0 until node.childCount) node.getChild(i)?.let { walk(it, depth + 1) }
            }
            walk(root, 0)
            val target = candidates.singleOrNull() ?: return false
            return agentSessionActive && target.refresh() &&
                target.contentDescription?.toString()?.trim()?.lowercase() == action &&
                target.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        }

        fun tapText(query: String): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.safeRoot() ?: return false
            val target = findMatching(root, query) ?: return false
            val clicked = target.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            target.recycle()
            return clicked
        }

        fun typeText(text: String): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.safeRoot() ?: return false
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            val target = focused ?: findEditable(root)
            if (target == null || target.isPassword) return false
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            val done = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            target.recycle()
            return done
        }

        /** Live swipe speed multiplier (1x, 2x, 3x), set from the overlay chips. */
        @Volatile
        var swipeMultiplier: Int = DEFAULT_SWIPE_MULTIPLIER
            private set

        @Volatile
        var continuousSwipeRunning: Boolean = false
            private set

        private val swipeHandler = Handler(Looper.getMainLooper())
        private var speedReceiver: BroadcastReceiver? = null
        private var continuousSwipeDirection: String? = null

        /** Reveals the speed chips on the overlay while a swipe is running. */
        fun showSpeedOnOverlay() {
            val service = instance ?: return
            VigilOverlayService.postStatus(
                service,
                listening = false,
                status = if (continuousSwipeRunning) {
                    "Swiping " + swipeMultiplier + "x \u2014 say \"stop swiping\""
                } else {
                    ""
                },
                multiplier = swipeMultiplier,
            )
        }

        fun setSwipeMultiplier(multiplier: Int): Boolean {
            swipeMultiplier = multiplier.coerceIn(1, 3)
            return true
        }

        /** A single swipe gesture; returns whether anything moved. */
        fun swipeStep(direction: String, multiplier: Int = swipeMultiplier): Boolean {
            if (!agentSessionActive) return false
            return performSwipeGesture(direction, multiplier, null)
        }

        /**
         * Repeats the swipe until [stopContinuousSwipe] is called, the session
         * ends, or a step fails. Backs "keep swiping down".
         */
        fun startContinuousSwipe(direction: String, multiplier: Int = swipeMultiplier): Boolean {
            if (instance == null || !agentSessionActive) return false
            stopContinuousSwipe()
            continuousSwipeDirection = direction
            continuousSwipeRunning = true
            showSpeedOnOverlay()
            val runnable = object : Runnable {
                override fun run() {
                    if (!continuousSwipeRunning) return
                    if (!agentSessionActive) {
                        stopContinuousSwipe()
                        return
                    }
                    performSwipeGesture(direction, multiplier) { ok ->
                        if (!continuousSwipeRunning) return@performSwipeGesture
                        if (!ok) {
                            stopContinuousSwipe()
                            return@performSwipeGesture
                        }
                        swipeHandler.postDelayed(this, intervalFor(multiplier))
                    }
                }
            }
            swipeHandler.postDelayed(runnable, 120L)
            return true
        }

        fun stopContinuousSwipe(): Boolean {
            continuousSwipeRunning = false
            continuousSwipeDirection = null
            swipeHandler.removeCallbacksAndMessages(null)
            showSpeedOnOverlay()
            return true
        }

        /** Gap between repeated gestures shrinks as the multiplier grows. */
        private fun intervalFor(multiplier: Int): Long =
            (BASE_SWIPE_INTERVAL_MS / multiplier.coerceAtLeast(1)).coerceAtLeast(180L)

        /**
         * A swipe implemented with ACTION_SCROLL_* performAction — the same
         * mechanism as [scroll]. The dispatchGesture API does not resolve in
         * this build environment, so scrolling actions are used instead.
         */
        private fun performSwipeGesture(
            direction: String,
            multiplier: Int,
            onDone: ((Boolean) -> Unit)?,
        ): Boolean {
            val service = instance
            if (service == null || !agentSessionActive) {
                onDone?.invoke(false)
                return false
            }
            val root = service.safeRoot(navigation = true)
            if (root == null) {
                onDone?.invoke(false)
                return false
            }
            val scrollable = findScrollable(root)
            if (scrollable == null) {
                onDone?.invoke(false)
                return false
            }
            val action = if (direction == "up") {
                AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
            } else {
                AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
            }
            val steps = multiplier.coerceIn(1, 3)
            var moved = false
            for (i in 0 until steps) {
                moved = scrollable.performAction(action) || moved
            }
            scrollable.recycle()
            onDone?.invoke(moved)
            return moved
        }

        fun scroll(direction: String, slow: Boolean): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            val root = service.safeRoot(navigation = true) ?: return false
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
            val root = service.safeRoot() ?: return false
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            val target = focused ?: findEditable(root)
            if (target == null || target.isPassword) return false
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            val typed = target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            target.recycle()
            if (!typed) return false
            val sendRoot = service.safeRoot() ?: return false
            val send = findMatching(sendRoot, "send") ?: findMatching(sendRoot, "Send message")
            if (send == null) return false
            val sent = send.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            send.recycle()
            return sent
        }

        private fun findMatching(root: AccessibilityNodeInfo, query: String): AccessibilityNodeInfo? {
            if (query.isBlank()) return null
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
        stopContinuousSwipe()
        runCatching { speedReceiver?.let { unregisterReceiver(it) } }
        speedReceiver = null
        return super.onUnbind(intent)
    }
}
