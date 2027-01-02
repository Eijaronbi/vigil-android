package com.vigil.vigil_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.util.Locale

/**
 * Keeps Vigil alive and listening when the screen is off.
 *
 * The microphone belongs to this service, not to the activity, so the wake
 * word keeps working after the user locks the phone or leaves the app. A
 * partial wake lock keeps the CPU busy enough for the recogniser.
 */
class VigilForegroundService : Service(), RecognitionListener {

    private var recognizer: SpeechRecognizer? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private val keepAwake = object : Runnable {
        override fun run() {
            acquireWakeLock()
            mainHandler.postDelayed(this, WAKE_LOCK_REFRESH_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        createChannel()
        val notification = buildNotification("Vigil is listening")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // The overlay pill drives listening without the app being opened.
        if (intent != null && intent.hasExtra(EXTRA_START_LISTENING)) {
            val wantListening = intent.getBooleanExtra(EXTRA_START_LISTENING, false)
            if (wantListening) beginListening() else endListening()
        }

        // Keep the always-on overlay in step with the recogniser.
        if (VigilOverlayService.canDraw(this)) {
            VigilOverlayService.start(this)
        }
        val text = intent?.getStringExtra("text") ?: "Vigil is listening"
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.notify(NOTIFICATION_ID, buildNotification(text))
        if (intent?.getBooleanExtra("listen", false) == true) {
            beginListening()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        endListening()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun beginListening() {
        if (active) {
            if (recognizer == null) startRecognizer()
            return
        }
        active = true
        acquireWakeLock()
        mainHandler.postDelayed(keepAwake, WAKE_LOCK_REFRESH_MS)
        startRecognizer()
        notifyState()
    }

    private fun startRecognizer() {
        if (!active) return
        val created = try {
            SpeechRecognizer.createSpeechRecognizer(applicationContext)
        } catch (_: Exception) {
            null
        }
        if (created == null) {
            mainHandler.postDelayed({ startRecognizer() }, RECOGNIZER_RETRY_MS)
            return
        }
        created.setRecognitionListener(this)
        recognizer = created
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.US.toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        }
        try {
            created.startListening(intent)
        } catch (_: IllegalStateException) {
            mainHandler.postDelayed({ startRecognizer() }, RECOGNIZER_RETRY_MS)
        } catch (e: SecurityException) {
            listener?.invoke(
                "wake_error",
                mapOf("code" to -1, "message" to (e.message ?: "microphone permission is missing")),
            )
            stopSelf()
        }
    }

    private fun endListening() {
        active = false
        mainHandler.removeCallbacks(keepAwake)
        releaseWakeLock()
        try {
            recognizer?.stopListening()
            recognizer?.destroy()
        } catch (_: Exception) {
        }
        recognizer = null
        notifyState()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            val lock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
            lock.setReferenceCounted(false)
            lock.acquire(WAKE_LOCK_TIMEOUT_MS)
            wakeLock = lock
        } catch (_: Exception) {
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        wakeLock = null
    }

    private fun notifyState() {
        listener?.invoke("listening_state", mapOf("listening" to active))
    }

    override fun onReadyForSpeech(params: Bundle?) {}

    override fun onBeginningOfSpeech() {}

    override fun onRmsChanged(rms: Float) {
        listener?.invoke("rms", mapOf("rms" to rms))
    }

    override fun onBufferReceived(buffer: ByteArray?) {}

    override fun onEndOfSpeech() {}

    override fun onError(error: Int) {
        listener?.invoke("wake_error", mapOf("code" to error))
        if (active) {
            mainHandler.postDelayed({ startRecognizer() }, RECOGNIZER_RETRY_MS)
        }
    }

    override fun onResults(results: Bundle?) {
        bestTranscript(results)?.let { text ->
            if (text.isNotEmpty()) {
                listener?.invoke("wake_result", mapOf("text" to text, "partial" to false))
            }
        }
        if (active) {
            mainHandler.postDelayed({ startRecognizer() }, RECOGNIZER_RETRY_MS)
        }
    }

    override fun onPartialResults(partialResults: Bundle?) {
    }

    override fun onEvent(eventType: Int, params: Bundle?) {}

    private fun bestTranscript(bundle: Bundle?): String? {
        val list = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
        return list?.firstOrNull()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Vigil service",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps Vigil listening and reading alerts"
            setShowBadge(false)
        }
        manager?.createNotificationChannel(channel)
    }

    private fun buildNotification(text: String): Notification {
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = if (launch != null) {
            PendingIntent.getActivity(
                this,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        } else null
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Vigil")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .setContentIntent(pending)
            .build()
    }

    companion object {
        const val CHANNEL_ID = "vigil_service"
        const val NOTIFICATION_ID = 4711
        /** Start (true) or stop (false) the recogniser from the overlay pill. */
        const val EXTRA_START_LISTENING = "start_listening"
        private const val WAKE_LOCK_TAG = "vigil:voice"
        private const val WAKE_LOCK_TIMEOUT_MS = 10 * 60 * 1000L
        private const val WAKE_LOCK_REFRESH_MS = 5 * 60 * 1000L
        private const val RECOGNIZER_RETRY_MS = 600L

        @Volatile
        var active = false
            private set

        @Volatile
        var listener: ((String, Any?) -> Unit)? = null

        fun start(context: Context, text: String, listen: Boolean = false) {
            val intent = Intent(context, VigilForegroundService::class.java).apply {
                putExtra("text", text)
                putExtra("listen", listen)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, VigilForegroundService::class.java))
        }

        fun startListening(context: Context) {
            start(context, "Vigil is listening", listen = true)
        }

        fun stopListening(context: Context) {
            active = false
            context.stopService(Intent(context, VigilForegroundService::class.java))
        }

        fun isListening(): Boolean = active
    }
}
