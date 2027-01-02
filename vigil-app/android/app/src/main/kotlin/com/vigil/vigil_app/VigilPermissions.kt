package com.vigil.vigil_app

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.PowerManager
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat

object VigilPermissions {

    fun runtime(kind: String?): String? = when (kind) {
        "microphone" -> Manifest.permission.RECORD_AUDIO
        "media_audio" -> if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
            else Manifest.permission.READ_EXTERNAL_STORAGE
        "camera" -> Manifest.permission.CAMERA
        "contacts" -> Manifest.permission.READ_CONTACTS
        "phone_state" -> Manifest.permission.READ_PHONE_STATE
        "call_phone" -> Manifest.permission.CALL_PHONE
        "answer_calls" -> Manifest.permission.ANSWER_PHONE_CALLS
        "notifications" -> if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null
        else -> null
    }

    fun check(context: Context, kind: String?): Boolean {
        if (kind != "notifications") runtime(kind)?.let { return granted(context, it) }
        return when (kind) {
            "notifications" -> NotificationManagerCompat.from(context).areNotificationsEnabled()
            "notification_access" -> NotificationManagerCompat.getEnabledListenerPackages(context)
                .contains(context.packageName)
            "overlay" -> Settings.canDrawOverlays(context)
            "accessibility" -> accessibilityEnabled(context)
            "battery" -> batteryUnrestricted(context)
            "app" -> true
            else -> false
        }
    }

    fun open(context: Context, kind: String?): Intent? {
        return when (kind) {
            "notification_access" -> if (Build.VERSION.SDK_INT >= 30) {
                Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                    Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                    ComponentName(context, VigilNotificationListenerService::class.java).flattenToString())
            } else Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            "overlay" -> Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}")
            )
            "accessibility" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            "notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            "battery" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:${context.packageName}"))
            "app", "microphone", "contacts", "call_phone", "answer_calls", "phone_state",
            "camera", "media_audio" -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}"))
            else -> null
        }
    }

    private fun granted(context: Context, permission: String): Boolean =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun accessibilityEnabled(context: Context): Boolean {
        val expected = "${context.packageName}/${VigilAccessibilityService::class.java.name}"
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    private fun batteryUnrestricted(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return pm.isIgnoringBatteryOptimizations(context.packageName)
    }
}
