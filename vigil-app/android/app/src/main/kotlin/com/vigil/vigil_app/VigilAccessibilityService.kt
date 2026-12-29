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
import android.graphics.Path
import android.os.Handler
import android.os.Looper
import android.view.GestureDescription
import android.view.GestureResultCallback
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
                    instance?.showSpeedOnOverlay()
                }
            }
        }
        runCatching { registerReceiver(speedReceiver, IntentFilter(ACTION_SET_SPEED)) }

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

        /** One real swipe gesture; blocking up to [GESTURE_TIMEOUT_MS]. */
        fun swipeStep(direction: String, multiplier: Int = swipeMultiplier): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            return service.performSwipeGesture(direction, multiplier, null)
        }

        /**
         * Repeats [swipeStep] until [stopContinuousSwipe] is called, the session
         * ends, or a gesture is cancelled. Backs "keep swiping down" and
         * "swipe down three times".
         */
        fun startContinuousSwipe(direction: String, multiplier: Int = swipeMultiplier): Boolean {
            val service = instance ?: return false
            if (!agentSessionActive) return false
            service.stopContinuousSwipe()
            continuousSwipeDirection = direction
            continuousSwipeRunning = true
            service.showSpeedOnOverlay()

            val runnable = object : Runnable {
                override fun run() {
                    if (!continuousSwipeRunning) return
                    if (!agentSessionActive) {
                        service.stopContinuousSwipe()
                        return
                    }
                    service.performSwipeGesture(direction, multiplier) { ok ->
                        if (!continuousSwipeRunning) return@performSwipeGesture
                        if (!ok) {
                            service.stopContinuousSwipe()
                            return@performSwipeGesture
                        }
                        service.swipeHandler.postDelayed(this, intervalFor(multiplier))
                    }
                }
            }
            service.swipeHandler.postDelayed(runnable, 120L)
            return true
        }

        fun stopContinuousSwipe(): Boolean {
            continuousSwipeRunning = false
            continuousSwipeDirection = null
            val service = instance ?: return true
            service.swipeHandler.removeCallbacksAndMessages(null)
            service.showSpeedOnOverlay()
            return true
        }

        /** Repeat count used by "swipe down three times". */
        fun repeatCount(): Int = REPEAT_COUNT

        /** Gesture duration shrinks as the multiplier grows so 3x covers ground faster. */
        private fun durationFor(multiplier: Int): Long =
            (BASE_SWIPE_DURATION_MS / multiplier.coerceAtLeast(1)).coerceAtLeast(120L)

        /** Gap between repeated gestures also shrinks with the multiplier. */
        private fun intervalFor(multiplier: Int): Long =
            (BASE_SWIPE_INTERVAL_MS / multiplier.coerceAtLeast(1)).coerceAtLeast(180L)

        /**
         * Real touch swipe via [AccessibilityService.dispatchGesture]. The
         * ACTION_SCROLL_* path only works on containers that advertise
         * scrollability, which most feeds (Facebook, X, Instagram) do not, so
         * gesture input is the reliable route. [onDone] is invoked on the main
         * thread when the gesture finishes; pass null to block instead.
         */
        private fun performSwipeGesture(
            direction: String,
            multiplier: Int,
            onDone: ((Boolean) -> Unit)?,
        ): Boolean {
            val service = instance ?: return false
            val bounds = service.rootInActiveWindow?.boundsInWindow ?: return false
            if (bounds.isEmpty) {
                bounds.recycle()
                return false
            }

            val goingDown = direction != "up"
            // Scrolling content down moves the finger up the screen.
            val travel = bounds.height() * SWIPE_FRACTION
            val fromY = if (goingDown) bounds.bottom - travel else bounds.top + travel
            val toY = if (goingDown) fromY - (travel + bounds.height() * 0.10f)
                      else fromY + (travel + bounds.height() * 0.10f)
            val x = bounds.centerX().toFloat()

            val path = Path().apply {
                moveTo(x, fromY)
                lineTo(x, toY)
            }
            val stroke = GestureDescription.StrokeDescription(path, 0, durationFor(multiplier))
            val gesture = GestureDescription.Builder().addStroke(stroke).build()
            bounds.recycle()

            val dispatched = runCatching {
                service.dispatchGesture(gesture, object : GestureResultCallback() {
                    override fun onCompleted(completedGesture: GestureDescription?) {
                        onDone?.invoke(true) ?: latchComplete(true)
                    }

                    override fun onCancelled(cancelledGesture: GestureDescription?) {
                        onDone?.invoke(false) ?: latchComplete(false)
                    }
                }, null)
            }.getOrDefault(false)

            if (!dispatched) {
                onDone?.invoke(false) ?: latchComplete(false)
                return false
            }

            if (onDone == null) {
                latchAwait(GESTURE_TIMEOUT_MS)
            }
            return dispatched
        }

        private val latchLock = Any()
        private var latchDone = false
        private var latchResult = false

        private fun latchComplete(result: Boolean) {
            synchronized(latchLock) {
                latchDone = true
                latchResult = result
                latchLock.notifyAll()
            }
        }

        private fun latchAwait(timeoutMs: Long): Boolean {
            synchronized(latchLock) {
                latchDone = false
                val deadline = System.currentTimeMillis() + timeoutMs
                while (!latchDone) {
                    val remaining = deadline - System.currentTimeMillis()
                    if (remaining <= 0) break
                    runCatching { latchLock.wait(remaining) }
                }
                return latchResult
            }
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
        stopContinuousSwipe()
        runCatching { speedReceiver?.let { unregisterReceiver(it) } }
        speedReceiver = null
        return super.onUnbind(intent)
    }
}
