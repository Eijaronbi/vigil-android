package com.vigil.vigil_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.annotation.NonNull
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Opens provider sign-in pages and reports the callback that comes back.
 *
 * Serves MethodChannel("com.vigil.vigil_app/deep_link") and
 * EventChannel("com.vigil.vigil_app/deep_link_events"). A link that arrives
 * while the app runs is pushed to Dart as a string event.
 */
class VigilDeepLinkPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    ActivityAware,
    EventChannel.StreamHandler {

    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var events: EventChannel.EventSink? = null
    private var activity: Activity? = null
    private var pending: String? = null

    override fun onAttachedToEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel = MethodChannel(binding.binaryMessenger, "com.vigil.vigil_app/deep_link")
        methodChannel.setMethodCallHandler(this)
        eventChannel = EventChannel(binding.binaryMessenger, "com.vigil.vigil_app/deep_link_events")
        eventChannel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        events = null
    }

    override fun onMethodCall(@NonNull call: MethodCall, @NonNull result: MethodChannel.Result) {
        when (call.method) {
            "openUrl" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrEmpty()) {
                    result.error("missing", "url argument required", null)
                    return
                }
                result.success(open(url))
            }
            else -> result.notImplemented()
        }
    }

    private fun open(url: String): Boolean {
        val context = activity ?: return false
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
        pending?.let {
            sink?.success(it)
            pending = null
        }
    }

    override fun onCancel(arguments: Any?) {
        events = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        handleIntent(binding.activity?.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        handleIntent(binding.activity?.intent)
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    /// Reads the link an activity was started with, if it carries one.
    fun handleIntent(intent: Intent?) {
        val data = intent?.data ?: return
        if (!data.scheme.equals("vigil", ignoreCase = true)) return
        deliver(data.toString())
    }

    private fun deliver(link: String) {
        val sink = events
        if (sink == null) {
            pending = link
            return
        }
        sink.success(link)
    }
}
