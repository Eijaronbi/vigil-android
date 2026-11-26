package com.vigil.vigil_app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Bundle
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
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
 * Serves MethodChannel("com.vigil/native"). TTS uses android.speech.tts.TextToSpeech;
 * the wake/command listener uses android.speech.SpeechRecognizer and pushes raw
 * transcripts to Dart as `wake_result` events. Barge-in uses the recognizer's
 * onRmsChanged while TTS is speaking, gated like lib/services/barge_in_service.dart
 * (user must be clearly louder than the TTS reference, sustained long enough).
 */
class VigilVoicePlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    RecognitionListener {

    private lateinit var tts: TextToSpeech
    private lateinit var channel: MethodChannel
    private var context: android.content.Context? = null
    private var recognizer: SpeechRecognizer? = null
    private var wakeEnabled = false

    private var ttsReferenceRms = DEFAULT_TTS_REFERENCE_RMS
    private var sustainedBargeInMs = 0L

    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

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
                if (call.argument<Boolean>("enabled") ?: true) {
                    startWakeListener()
                } else {
                    stopWakeListener()
                }
                result.success(true)
            }
            "wake_enabled" -> result.success(wakeEnabled)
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
                val intent = when (kind) {
                    "notification_access" ->
                        Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                    "overlay" ->
                        Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${ctx.packageName}"))
                    "accessibility" ->
                        Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                    "app" ->
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}"))
                    else -> null
                }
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
            "battery" -> {
                val bm = context?.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                result.success(bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
            }
            "a11y_read" -> result.success(VigilAccessibilityService.lastScreenText)
            else -> result.notImplemented()
        }
    }

    private fun startWakeListener() {
        val ctx = context ?: return
        if (recognizer != null) return
        val sr = SpeechRecognizer.createSpeechRecognizer(ctx)
        sr.setRecognitionListener(this)
        recognizer = sr
        wakeEnabled = true
        startRecognition()
    }

    private fun startRecognition() {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.US.toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        }
        try {
            recognizer?.startListening(intent)
        } catch (_: IllegalStateException) {
            // SpeechRecognizer throws when restarted too quickly; retry shortly.
            mainHandler.postDelayed({ startRecognition() }, RECOGNITION_RESTART_DELAY_MS)
        }
    }

    private fun stopWakeListener() {
        recognizer?.stopListening()
        recognizer?.destroy()
        recognizer = null
        wakeEnabled = false
        sustainedBargeInMs = 0L
    }

    private fun emit(method: String, arguments: Any?) {
        try {
            channel.invokeMethod(method, arguments)
        } catch (_: IllegalStateException) {
            // Channel already detached during engine teardown.
        }
    }

    // --- RecognitionListener ---

    override fun onReadyForSpeech(params: Bundle?) {}

    override fun onBeginningOfSpeech() {}

    override fun onRmsChanged(rms: Float) {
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
    }

    override fun onBufferReceived(buffer: ByteArray?) {}

    override fun onEndOfSpeech() {}

    override fun onError(error: Int) {
        emit("wake_error", mapOf("code" to error))
        if (wakeEnabled) startRecognition()
    }

    override fun onResults(results: Bundle?) {
        bestTranscript(results)?.let { text ->
            if (text.isNotEmpty()) {
                emit("wake_result", mapOf("text" to text, "partial" to false))
            }
        }
        if (wakeEnabled) startRecognition()
    }

    override fun onPartialResults(partialResults: Bundle?) {
        bestTranscript(partialResults)?.let { text ->
            if (text.isNotEmpty()) {
                emit("wake_result", mapOf("text" to text, "partial" to true))
            }
        }
    }

    override fun onEvent(eventType: Int, params: Bundle?) {}

    private fun bestTranscript(bundle: Bundle?): String? {
        val list = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
        return list?.firstOrNull()
    }

    override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        stopWakeListener()
        channel.setMethodCallHandler(null)
        tts.stop()
        tts.shutdown()
        context = null
    }

    companion object {
        private const val CHANNEL = "com.vigil/native"
        private const val BARGE_IN_RATIO = 3.0
        private const val BARGE_IN_MIN_SUSTAINED_MS = 200L
        private const val BARGE_IN_FRAME_MS = 50L
        private const val DEFAULT_TTS_REFERENCE_RMS = 10.0
        private const val RECOGNITION_RESTART_DELAY_MS = 250L
    }
}

