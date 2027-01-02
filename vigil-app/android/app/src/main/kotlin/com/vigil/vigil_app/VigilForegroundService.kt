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

    private val retry = Runnable { startRecognizer() }
    private val watchdog = Runnable { scheduleRetry() }

    private fun scheduleRetry() {
        mainHandler.removeCallbacks(watchdog)
        mainHandler.removeCallbacks(retry)
        val previous = recognizer
        recognizer = null
        runCatching { previous?.destroy() }
        if (active) mainHandler.postDelayed(retry, RECOGNIZER_RETRY_MS)
    }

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
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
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
        if (intent == null || intent.action == ACTION_STOP) {
            endListening()
            stopSelf()
            return START_NOT_STICKY
        }
        val text = intent.getStringExtra("text") ?: "Vigil is listening"
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.notify(NOTIFICATION_ID, buildNotification(text))
        if (intent.getBooleanExtra("listen", false)) {
            beginListening()
        }
        return START_NOT_STICKY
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
        if (!active || recognizer != null) return
        if (listener == null || !SpeechRecognizer.isRecognitionAvailable(this)) {
            endListening()
            stopSelf()
            return
        }
        val created = try {
            SpeechRecognizer.createSpeechRecognizer(applicationContext)
        } catch (_: Exception) {
            null
        }
        if (created == null) {
            scheduleRetry()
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
            mainHandler.postDelayed(watchdog, 45000L)
            created.startListening(intent)
        } catch (_: IllegalStateException) {
            scheduleRetry()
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
        mainHandler.removeCallbacks(retry)
        mainHandler.removeCallbacks(watchdog)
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
        // Renew before the previous timeout; never leave a gap between leases.
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            val lock = wakeLock ?: pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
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
        VigilOverlayService.listeningChanged(active)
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
        if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
            endListening()
            stopSelf()
        } else if (active) {
            scheduleRetry()
        }
    }

    override fun onResults(results: Bundle?) {
        if (!active) return
        val locked = getSystemService(android.app.KeyguardManager::class.java)?.isDeviceLocked != false
        bestTranscript(results)?.let { text ->
            if (text.isNotEmpty()) {
                listener?.invoke("wake_result", mapOf("text" to text, "partial" to false, "locked" to locked))
            }
        }
        if (active) {
            scheduleRetry()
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
        val stop = PendingIntent.getService(this, 1,
            Intent(this, VigilForegroundService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return builder
            .addAction(android.R.drawable.ic_media_pause, "Stop listening", stop)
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
        private const val ACTION_STOP = "com.vigil.STOP_LISTENING"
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
