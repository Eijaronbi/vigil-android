package com.vigil.vigil_app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.Manifest
import android.media.AudioManager
import android.os.BatteryManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.view.KeyEvent
import androidx.annotation.NonNull
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.Result
import java.util.Locale
import java.util.UUID

/**
 * Native TTS + wake word + voice command plugin.
 *
 * Serves MethodChannel("com.vigil/native"). TTS uses android.speech.tts.TextToSpeech.
 * The wake/command listener lives in VigilForegroundService so it keeps listening
 * with the screen off; the service pushes raw transcripts here and they reach
 * Dart as `wake_result` events. Barge-in uses the recogniser's onRmsChanged while
 * TTS is speaking, gated like lib/services/barge_in_service.dart (the user must
 * be clearly louder than the TTS reference, sustained long enough).
 */
class VigilVoicePlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler {

    private lateinit var tts: TextToSpeech
    private lateinit var channel: MethodChannel
    private var context: android.content.Context? = null

    private var ttsReferenceRms = DEFAULT_TTS_REFERENCE_RMS
    private var sustainedBargeInMs = 0L

    override fun onAttachedToEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        tts = TextToSpeech(binding.applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                tts.language = Locale.US
                tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) {
                        emit("tts_done", mapOf("utteranceId" to utteranceId))
                    }
                    @Deprecated("Deprecated in Java")
                    override fun onError(errorMessage: String) {
                        emit("tts_error", mapOf("error" to errorMessage))
                    }
                    override fun onError(utteranceId: String?, errorCode: Int) {
                        emit("tts_error", mapOf("utteranceId" to utteranceId, "code" to errorCode))
                    }
                })
            }
        }
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        eventSink = { method, arguments -> emit(method, arguments) }
        VigilForegroundService.listener = { method, arguments -> onServiceEvent(method, arguments) }
        VigilNotificationListenerService.listener = object : VigilNotificationListenerService.Listener {
            override fun onNotification(entry: Map<String, Any>) {
                emit("notification", entry)
            }

            override fun onRemoved(key: String) {
                emit("notification_removed", mapOf("key" to key))
            }
        }
    }

    override fun onMethodCall(@NonNull call: MethodCall, @NonNull result: Result) {
        when (call.method) {
            "tts_speak" -> {
                val text = call.argument<String>("text") ?: ""
                if (text.isEmpty()) {
                    result.success(false)
                    return
                }
                tts.stop()
                tts.speak(text, TextToSpeech.QUEUE_ADD, null, UUID.randomUUID().toString())
                result.success(true)
            }
            "tts_stop" -> {
                tts.stop()
                result.success(true)
            }
            "tts_isSpeaking" -> result.success(tts.isSpeaking)
            "tts_get_voices" -> {
                val voices = tts.voices?.map { v ->
                    mapOf(
                        "name" to v.name,
                        "locale" to v.locale.toLanguageTag(),
                        "network" to v.isNetworkConnectionRequired
                    )
                }?.toList() ?: emptyList<Map<String, Any>>()
                result.success(voices)
            }
            "tts_set_voice" -> {
                val name = call.argument<String>("name")
                if (name == null) {
                    result.error("missing", "name argument required", null)
                    return
                }
                var ok = false
                val match = tts.voices?.firstOrNull { it.name == name }
                if (match != null) {
                    ok = tts.setVoice(match) == TextToSpeech.SUCCESS
                } else {
                    // Fall back to a locale match on the leading tag (e.g. "en-US").
                    val tag = name.split(' ').first()
                    try {
                        val loc = Locale.forLanguageTag(tag)
                        ok = tts.setLanguage(loc) == TextToSpeech.SUCCESS
                    } catch (_: Exception) {
                        ok = false
                    }
                }
                result.success(ok)
            }
            "wake_start" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                if (call.argument<Boolean>("enabled") ?: true) {
                    if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(false)
                        return
                    }
                    try {
                        VigilForegroundService.startListening(ctx)
                    } catch (_: RuntimeException) {
                        result.success(false)
                        return
                    }
                } else {
                    VigilForegroundService.stopListening(ctx)
                }
                result.success(true)
            }
            "wake_enabled" -> result.success(VigilForegroundService.isListening())
            "set_barge_in_reference" -> {
                ttsReferenceRms = call.argument<Double>("rms") ?: DEFAULT_TTS_REFERENCE_RMS
                result.success(true)
            }
            "volume_duck", "volume_restore" -> {
                val am = context?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                val direction = if (call.method == "volume_duck") {
                    AudioManager.ADJUST_LOWER
                } else {
                    AudioManager.ADJUST_RAISE
                }
                am?.adjustStreamVolume(AudioManager.STREAM_MUSIC, direction, 0)
                result.success(true)
            }
            "launch_app" -> {
                val ctx = context
                val pkg = call.argument<String>("package")
                if (ctx == null || pkg.isNullOrEmpty()) {
                    result.error("missing", "package argument required", null)
                    return
                }
                val launch = try {
                    ctx.packageManager.getLaunchIntentForPackage(pkg)
                } catch (_: Exception) {
                    null
                }
                if (launch != null) {
                    launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    ctx.startActivity(launch)
                    result.success(true)
                } else {
                    result.error("package_not_found", "no launch intent for $pkg", null)
                }
            }
            "open_setting" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                val kind = call.argument<String>("kind")
                val intent = VigilPermissions.open(ctx, kind)
                if (intent == null) {
                    result.error("unknown_kind", "unknown settings kind: $kind", null)
                    return
                }
                try {
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    ctx.startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.error("open_failed", "failed to open settings for kind: $kind", null)
                }
            }
            "media_play", "media_pause", "media_next" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                val key = when (call.method) {
                    "media_play" -> KeyEvent.KEYCODE_MEDIA_PLAY
                    "media_pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
                    else -> KeyEvent.KEYCODE_MEDIA_NEXT
                }
                // Best-effort transport control via media-button broadcast; the
                // system routes it to the foreground media session/player.
                ctx.sendBroadcast(
                    Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                        putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, key))
                    }
                )
                ctx.sendBroadcast(
                    Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                        putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_UP, key))
                    }
                )
                result.success(true)
            }
            "media_library_list" -> {
                val ctx = context ?: run {
                    result.success(emptyList<Map<String, Any>>())
                    return
                }
                val query = call.argument<String>("query") ?: ""
                if (!VigilMedia.hasPermission(ctx)) {
                    result.error(
                        "permission",
                        "READ_MEDIA_AUDIO is not granted",
                        null,
                    )
                    return
                }
                result.success(VigilMedia.list(ctx, query))
            }
            "media_library_play" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                val title = call.argument<String>("title")
                if (title != null && title.isNotBlank()) {
                    result.success(VigilMedia.playTitle(ctx, title))
                    return
                }
                val id = call.argument<Number>("id")?.toLong()
                if (id == null) {
                    result.error("missing", "id or title argument required", null)
                    return
                }
                result.success(VigilMedia.playResult(ctx, id))
            }
            "media_library_queue" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                val rows = call.argument<List<Map<String, Any>>>("tracks") ?: emptyList()
                val start = call.argument<Number>("index")?.toInt() ?: 0
                result.success(VigilMedia.playQueue(ctx, rows, start))
            }
            "media_library_next" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                result.success(VigilMedia.next(ctx))
            }
            "media_library_previous" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                result.success(VigilMedia.previous(ctx))
            }
            "media_library_pause" -> result.success(VigilMedia.pause())
            "media_library_resume" -> result.success(VigilMedia.resume())
            "media_library_seek" -> {
                val seconds = call.argument<Number>("seconds")?.toInt() ?: 0
                result.success(VigilMedia.seek(seconds))
            }
            "media_library_status" -> result.success(VigilMedia.status())
            "media_library_stop" -> {
                VigilMedia.stop()
                result.success(true)
            }
            "audio_record_start" -> {
                val ctx = context ?: run {
                    result.error("no_context", "no Android context", null)
                    return
                }
                try {
                    result.success(VigilMedia.recordStart(ctx))
                } catch (e: Exception) {
                    result.error("record_failed", e.message ?: "could not start recording", null)
                }
            }
            "audio_record_stop" -> result.success(VigilMedia.recordStop())
            "audio_play_file" -> {
                val path = call.argument<String>("path") ?: ""
                result.success(VigilMedia.playFile(path))
            }
            "audio_stop" -> {
                VigilMedia.stop()
                result.success(true)
            }
            "clipboard_write" -> {
                val ctx = context ?: run {
                    result.success(false)
                    return
                }
                val text = call.argument<String>("text")
                if (text == null) {
                    result.error("missing", "text argument required", null)
                    return
                }
                val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.setPrimaryClip(ClipData.newPlainText("vigil", text))
                result.success(true)
            }
            "clipboard_read" -> {
                val ctx = context
                val cm = ctx?.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                val text = cm?.primaryClip?.takeIf { it.itemCount > 0 }
                    ?.getItemAt(0)?.coerceToText(ctx)
                result.success(text)
            }
            "media_seek" -> {
                val ctx = context
                val seconds = call.argument<Int>("seconds") ?: 0
                result.success(ctx?.let { VigilDeviceCapabilities.mediaSeek(it, seconds) } ?: false)
            }
            "media_position" -> {
                val ctx = context
                val position = ctx?.let { VigilDeviceCapabilities.mediaPosition(it) }
                result.success(position?.toInt())
            }
            "battery_level" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.batteryLevel(it) } ?: 0)
            }
            "battery" -> {
                val bm = context?.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                result.success(bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
            }
            "a11y_read" -> result.success(VigilAccessibilityService.readScreen())
            "check_setting" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                val kind = call.argument<String>("kind")
                result.success(VigilPermissions.check(ctx, kind))
            }
            "torch_set" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                val on = call.argument<Boolean>("on") ?: false
                result.success(VigilDeviceCapabilities.torchSet(ctx, on))
            }
            "torch_available" -> {
                val ctx = context
                result.success(ctx != null && VigilDeviceCapabilities.torchAvailable(ctx))
            }
            "volume_get" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.volumeGet(it) } ?: 0)
            }
            "volume_max" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.volumeMax(it) } ?: 0)
            }
            "volume_set" -> {
                val ctx = context
                val level = call.argument<Int>("level")
                if (ctx == null || level == null) {
                    result.error("missing", "level argument required", null)
                    return
                }
                result.success(VigilDeviceCapabilities.volumeSet(ctx, level))
            }
            "volume_up" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.volumeAdjust(it, 1) } ?: 0)
            }
            "volume_down" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.volumeAdjust(it, -1) } ?: 0)
            }
            "volume_duck" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.volumeDuck(it) } ?: 0)
            }
            "media_previous" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                VigilDeviceCapabilities.mediaPrevious(ctx)
                result.success(true)
            }
            "launch_app_label" -> {
                val ctx = context
                val label = call.argument<String>("label")
                if (ctx == null || label.isNullOrEmpty()) {
                    result.error("missing", "label argument required", null)
                    return
                }
                val intent = VigilDeviceCapabilities.launchIntentByLabel(ctx, label)
                if (intent == null) {
                    result.error("app_not_found", "no app matched label: $label", null)
                    return
                }
                ctx.startActivity(intent)
                result.success(true)
            }
            "app_list" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.appLabels(it) } ?: emptyList<Map<String, Any>>())
            }
            "contact_search" -> {
                val ctx = context
                val query = call.argument<String>("query")
                if (ctx == null || query.isNullOrEmpty()) {
                    result.error("missing", "query argument required", null)
                    return
                }
                result.success(VigilDeviceCapabilities.searchContacts(ctx, query))
            }
            "call_place" -> {
                val ctx = context
                val number = call.argument<String>("number")
                if (ctx == null || number.isNullOrEmpty()) {
                    result.error("missing", "number argument required", null)
                    return
                }
                result.success(VigilDeviceCapabilities.placeCall(ctx, number))
            }
            "call_answer" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.answerCall(it) } ?: mapOf("ok" to false, "reason" to "no_context"))
            }
            "call_request_dialer" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.requestDialerRole(it) } ?: false)
            }
            "call_state" -> {
                val ctx = context
                result.success(ctx?.let { VigilDeviceCapabilities.callState(it) } ?: "unknown")
            }
            "caller_name" -> {
                val ctx = context
                val number = call.argument<String>("number")
                if (ctx == null || number.isNullOrEmpty()) {
                    result.success(null)
                    return
                }
                result.success(VigilDeviceCapabilities.contactNameForNumber(ctx, number))
            }
            "screen_text" -> result.success(VigilAccessibilityService.readScreen())
            "screen_nodes" -> result.success(VigilAccessibilityService.nodes())
            "agent_start" -> {
                VigilAccessibilityService.startAgentSession()
                result.success(true)
            }
            "agent_stop" -> {
                VigilAccessibilityService.stopAgentSession()
                result.success(true)
            }
            "agent_open_app" -> {
                val label = call.argument<String>("label")
                if (label.isNullOrEmpty()) {
                    result.error("missing", "label argument required", null)
                    return
                }
                result.success(VigilAccessibilityService.openApp(label))
            }
            "facebook_navigate" -> result.success(
                VigilAccessibilityService.navigateFacebook(call.argument<String>("action").orEmpty())
            )
            "agent_tap" -> {
                val query = call.argument<String>("query")
                if (query.isNullOrEmpty()) {
                    result.error("missing", "query argument required", null)
                    return
                }
                result.success(VigilAccessibilityService.tapText(query))
            }
            "agent_type" -> {
                val text = call.argument<String>("text")
                if (text.isNullOrEmpty()) {
                    result.error("missing", "text argument required", null)
                    return
                }
                result.success(VigilAccessibilityService.typeText(text))
            }
            "agent_scroll" -> {
                val direction = call.argument<String>("direction") ?: "down"
                val slow = call.argument<Boolean>("slow") ?: false
                result.success(VigilAccessibilityService.scroll(direction, slow))
            }
            // Real touch swipe (dispatchGesture) so feeds that do not advertise
            // scrollability can still be scrolled by voice.
            "agent_swipe" -> {
                val direction = call.argument<String>("direction") ?: "down"
                val multiplier = call.argument<Int>("multiplier")
                    ?: VigilAccessibilityService.swipeMultiplier
                result.success(VigilAccessibilityService.swipeStep(direction, multiplier))
            }
            "agent_swipe_continuous" -> {
                val direction = call.argument<String>("direction") ?: "down"
                val multiplier = call.argument<Int>("multiplier")
                    ?: VigilAccessibilityService.swipeMultiplier
                result.success(VigilAccessibilityService.startContinuousSwipe(direction, multiplier))
            }
            "agent_swipe_stop" ->
                result.success(VigilAccessibilityService.stopContinuousSwipe())
            "agent_swipe_speed" -> {
                val multiplier = call.argument<Int>("multiplier") ?: 1
                VigilAccessibilityService.setSwipeMultiplier(multiplier)
                VigilAccessibilityService.showSpeedOnOverlay()
                result.success(VigilAccessibilityService.swipeMultiplier)
            }
            // Always-on overlay: talk to Vigil from inside any other app.
            "overlay_start" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                if (VigilOverlayService.canDraw(ctx)) {
                    result.success(VigilOverlayService.start(ctx))
                } else {
                    result.error("permission", "draw-over-apps permission not granted", null)
                }
            }
            "overlay_stop" -> {
                VigilOverlayService.stop(context!!)
                result.success(true)
            }
            "overlay_can_draw" -> result.success(VigilOverlayService.canDraw(context!!))
            "overlay_status" -> {
                VigilAccessibilityService.showSpeedOnOverlay()
                result.success(true)
            }
            "agent_observe" -> result.success(VigilAccessibilityService.observe())
            "agent_send_message" -> {
                val text = call.argument<String>("text")
                if (text.isNullOrEmpty()) {
                    result.error("missing", "text argument required", null)
                    return
                }
                result.success(VigilAccessibilityService.sendMessage(text))
            }
            "foreground_start" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                val text = call.argument<String>("text") ?: "Vigil is listening"
                VigilForegroundService.start(ctx, text)
                result.success(true)
            }
            "foreground_stop" -> {
                val ctx = context
                if (ctx == null) {
                    result.success(false)
                    return
                }
                VigilForegroundService.stop(ctx)
                result.success(true)
            }
            "notification_access_state" -> {
                val ctx = context
                val allowed = ctx != null && VigilPermissions.check(ctx, "notification_access")
                result.success(allowed || VigilNotificationListenerService.connected())
            }
            "notification_list" -> result.success(VigilNotificationListenerService.recentNotifications)
            "notification_reply" -> {
                val ctx = context
                val key = call.argument<String>("key")
                val text = call.argument<String>("text")
                if (ctx == null || key.isNullOrEmpty() || text.isNullOrEmpty()) {
                    result.success(false)
                    return
                }
                result.success(VigilNotificationListenerService.reply(ctx, key, text))
            }
            else -> result.notImplemented()
        }
    }

    private fun onServiceEvent(method: String, arguments: Any?) {
        if (method == "rms") {
            val rms = (arguments as? Map<*, *>)?.get("rms") as? Float ?: 0f
            if (tts.isSpeaking) {
                val threshold = ttsReferenceRms * BARGE_IN_RATIO
                sustainedBargeInMs =
                    if (rms > threshold) sustainedBargeInMs + BARGE_IN_FRAME_MS else 0L
                if (sustainedBargeInMs >= BARGE_IN_MIN_SUSTAINED_MS) {
                    sustainedBargeInMs = 0L
                    tts.stop()
                    emit("barge_in", mapOf("interrupted" to true))
                }
            } else {
                sustainedBargeInMs = 0L
            }
            return
        }
        emit(method, arguments)
    }

    private fun emit(method: String, arguments: Any?) {
        try {
            channel.invokeMethod(method, arguments)
        } catch (_: IllegalStateException) {
            // Channel already detached during engine teardown.
        }
    }

    override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        VigilForegroundService.stopListening(binding.applicationContext)
        VigilForegroundService.listener = null
        eventSink = null
        VigilNotificationListenerService.listener = null
        channel.setMethodCallHandler(null)
        tts.stop()
        tts.shutdown()
        context = null
    }

    companion object {
        private const val CHANNEL = "com.vigil/native"

        @Volatile
        var eventSink: ((String, Any?) -> Unit)? = null
        private const val BARGE_IN_RATIO = 3.0
        private const val BARGE_IN_MIN_SUSTAINED_MS = 200L
        private const val BARGE_IN_FRAME_MS = 50L
        private const val DEFAULT_TTS_REFERENCE_RMS = 10.0
    }
}

