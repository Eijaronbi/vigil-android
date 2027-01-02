package com.vigil.vigil_app

import android.content.Intent
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private val grantCode = 5721

    private fun requestAccess(kind: String, result: MethodChannel.Result) {
        val debug = applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (debug) android.util.Log.d("VigilPermission", "request $kind")
        if (pending != null) return result.success(false)
        if (VigilPermissions.check(this, kind)) return result.success(true)
        val permission = VigilPermissions.runtime(kind)
        val previous = getSharedPreferences("permission_requests", MODE_PRIVATE)
        try {
            if (permission != null && checkSelfPermission(permission) != android.content.pm.PackageManager.PERMISSION_GRANTED &&
                (!previous.getBoolean(permission, false) || shouldShowRequestPermissionRationale(permission))) {
                pending = result
                requestPermissions(arrayOf(permission), grantCode)
                previous.edit().putBoolean(permission, true).apply()
                return
            }
            val intent = VigilPermissions.open(this, kind) ?: return result.success(false)
            startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            if (debug) android.util.Log.d("VigilPermission", "request failed: ${error.javaClass.simpleName}")
            pending = null
            val fallback = when (kind) {
                "notification_access" -> Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                "battery" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                "overlay" -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)
                else -> null
            }
            result.success(fallback != null && runCatching { startActivity(fallback) }.isSuccess)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == grantCode) {
            val callback = pending
            pending = null
            callback?.success(grantResults.isNotEmpty())
        }
    }

    private var deepLink: VigilDeepLinkPlugin? = null

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Register through the engine plugin registry: this constructs the
        // FlutterPluginBinding for us (the brief's onAttachedToEngine(binaryMessenger)
        // snippet does not type-check) and guarantees onDetachedFromEngine fires.
        flutterEngine.plugins.add(VigilVoicePlugin())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.vigil/permissions")
            .setMethodCallHandler { call, result ->
                if (call.method == "request") requestAccess(call.argument<String>("kind") ?: "", result)
                else result.notImplemented()
            }
        val links = VigilDeepLinkPlugin()
        deepLink = links
        flutterEngine.plugins.add(links)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deepLink?.handleIntent(intent)
    }
}
