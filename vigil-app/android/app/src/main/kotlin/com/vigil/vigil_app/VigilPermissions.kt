package com.vigil.vigil_app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat

object VigilPermissions {

    fun check(context: Context, kind: String?): Boolean {
        return when (kind) {
            "microphone" -> granted(context, Manifest.permission.RECORD_AUDIO)
            "media_audio" -> VigilMedia.hasPermission(context)
            "camera" -> granted(context, Manifest.permission.CAMERA)
            "contacts" -> granted(context, Manifest.permission.READ_CONTACTS)
            "phone_state" -> granted(context, Manifest.permission.READ_PHONE_STATE)
            "call_phone" -> granted(context, Manifest.permission.CALL_PHONE)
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
            "notification_access" -> Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            "overlay" -> Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}")
            )
            "accessibility" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            "app" -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}")
            )
            "microphone" -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}")
            )
            "notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            "battery" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            "contacts" -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}")
            )
            "call_phone" -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}")
            )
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
