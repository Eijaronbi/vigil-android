package com.vigil.vigil_app

import android.app.Notification
import android.app.RemoteInput
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.util.concurrent.ConcurrentHashMap

class VigilNotificationListenerService : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val notification = sbn?.notification ?: return
        val pkg = sbn.packageName ?: return
        if (pkg == packageName) return
        val title = notification.extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val body = notification.extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        if (title.isEmpty() && body.isEmpty()) return

        val replyAction = notification.actions?.firstOrNull { action ->
            action.remoteInputs?.any { it.allowFreeFormInput } == true
        }
        if (replyAction != null) {
            replyActions[sbn.key] = replyAction
        } else {
            replyActions.remove(sbn.key)
        }

        val appLabel = try {
            val info = packageManager.getApplicationInfo(pkg, 0)
            packageManager.getApplicationLabel(info).toString()
        } catch (_: Exception) {
            pkg
        }

        val entry = mapOf(
            "package" to pkg,
            "appLabel" to appLabel,
            "title" to title.take(160),
            "body" to body.take(400),
            "postedAt" to sbn.postTime,
            "key" to sbn.key,
            "canReply" to (replyAction != null),
            "replyLabel" to (replyAction?.title?.toString() ?: "")
        )
        recentNotifications = (listOf(entry) + recentNotifications).take(MAX_RECENT)
        listener?.onNotification(entry)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        super.onNotificationRemoved(sbn)
        val key = sbn?.key ?: return
        replyActions.remove(key)
        recentNotifications = recentNotifications.filterNot { it["key"] == key }
        listener?.onRemoved(key)
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        active = true
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        active = false
    }

    interface Listener {
        fun onNotification(entry: Map<String, Any>)
        fun onRemoved(key: String) {}
    }

    companion object {
        private const val MAX_RECENT = 50

        private val replyActions = ConcurrentHashMap<String, Notification.Action>()

        @Volatile
        var active: Boolean = false
            private set

        @Volatile
        var listener: Listener? = null

        @Volatile
        var recentNotifications: List<Map<String, Any>> = emptyList()
            private set

        fun connected(): Boolean = active

        fun canReply(key: String): Boolean = replyActions.containsKey(key)

        fun reply(context: Context, key: String, text: String): Boolean {
            val action = replyActions[key] ?: return false
            val platformInputs = action.remoteInputs ?: return false
            if (platformInputs.isEmpty()) return false
            return try {
                val inputs = platformInputs
                val intent = Intent()
                val results = Bundle()
                for (input in inputs) {
                    results.putCharSequence(input.resultKey, text)
                }
                RemoteInput.addResultsToIntent(inputs, intent, results)
                action.actionIntent.send(context, 0, intent)
                true
            } catch (_: Exception) {
                false
            }
        }
    }
}
