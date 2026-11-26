package com.vigil.vigil_app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Background accessibility bridge that records the most recent on-screen text.
 *
 * VigilVoicePlugin's `a11y_read` method returns the text this service captured
 * from window/notification/text-change events. Reading works only while the
 * user has enabled "VIGIL screen reader" in Android Settings > Accessibility.
 * It is intentionally passive: it never performs actions, only reads nodes.
 */
class VigilAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        serviceInfo = serviceInfo.apply {
            eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
                AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED or
                AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED
            feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            notificationTimeout = 200
            flags = AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        val text = event.text?.firstOrNull()?.takeIf { it.isNotBlank() }?.toString()
            ?: event.source?.let(::collectText)
        if (!text.isNullOrBlank()) {
            lastScreenText = text.take(MAX_TEXT_CHARS)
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

    companion object {
        private const val MAX_TEXT_CHARS = 512
        private const val MAX_DEPTH = 6

        @Volatile
        var lastScreenText: String? = null
            private set
    }
}

