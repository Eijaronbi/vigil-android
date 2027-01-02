package com.vigil.vigil_app

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Grammarly-style always-on voice overlay.
 *
 * Sits above every other app using [WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY]
 * so a command can be spoken without opening Vigil. The mic pill is draggable, shows
 * live transcript state, and exposes the swipe speed selector used by the accessibility
 * service while a scroll is running.
 */
class VigilOverlayService : Service() {

    private lateinit var windowManager: WindowManager
    private var overlayView: View? = null
    private var micPill: View? = null
    private var speedRow: LinearLayout? = null
    private var statusText: TextView? = null

    private val handler = Handler(Looper.getMainLooper())
    private var listening = false
    private var swipeMultiplier = 1

    /** Current swipe speed shown on the overlay, in whole-number multipliers. */
    private val speeds = intArrayOf(1, 2, 3)

    companion object {
        const val ACTION_START = "com.vigil.vigil_app.OVERLAY_START"
        const val ACTION_STOP = "com.vigil.vigil_app.OVERLAY_STOP"
        const val EXTRA_LISTENING = "listening"
        const val EXTRA_STATUS = "status"
        const val EXTRA_MULTIPLIER = "multiplier"
        const val EXTRA_SPEEDS = "speeds"

        fun canDraw(context: Context): Boolean =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Settings.canDrawOverlays(context)
            } else true

        private var visible: VigilOverlayService? = null

        fun listeningChanged(active: Boolean) {
            visible?.apply {
                listening = active
                statusText?.text = if (active) "Listening…" else "Vigil ready"
                renderListening()
            }
        }

        fun start(context: Context): Boolean = canDraw(context) &&
            deliver(context, Intent(context, VigilOverlayService::class.java).setAction(ACTION_START))

        fun stop(context: Context) {
            context.stopService(Intent(context, VigilOverlayService::class.java))
        }

        fun postStatus(context: Context, listening: Boolean, status: String, multiplier: Int) {
            if (visible == null) return
            val intent = Intent(context, VigilOverlayService::class.java)
                .setAction(ACTION_STATUS)
                .putExtra(EXTRA_LISTENING, listening)
                .putExtra(EXTRA_STATUS, status)
                .putExtra(EXTRA_MULTIPLIER, multiplier)
            deliver(context, intent)
        }

        private fun deliver(context: Context, intent: Intent): Boolean {
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: Exception) {
                false
            }
        }

        const val ACTION_STATUS = "com.vigil.vigil_app.OVERLAY_STATUS"
        private const val CHANNEL_ID = "vigil_overlay"
        private const val NOTIFICATION_ID = 4712
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        ensureForeground()
        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureForeground()
        if (!canDraw(this) || (intent?.action == ACTION_STATUS && overlayView == null)) {
            stopSelf()
            return START_NOT_STICKY
        }
        when (intent?.action) {
            ACTION_STOP -> {
                removeOverlay()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_STATUS -> {
                listening = intent.getBooleanExtra(EXTRA_LISTENING, listening)
                swipeMultiplier = intent.getIntExtra(EXTRA_MULTIPLIER, swipeMultiplier)
                statusText?.text = intent.getStringExtra(EXTRA_STATUS).orEmpty()
                renderListening()
                renderSpeeds()
            }
            else -> buildOverlay()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        visible = null
        removeOverlay()
        super.onDestroy()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun buildOverlay() {
        if (overlayView != null) return

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(12, 10, 12, 10)
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = 28f
                setColor(0xE60A0C0B.toInt())
                setStroke(2, 0xFF3DFF8C.toInt())
            }
        }

        // Status line: transcript / spoken result / "swiping 2x"
        statusText = TextView(this).apply {
            text = "Vigil ready"
            setTextColor(0xFFECF1EE.toInt())
            textSize = 12f
            maxLines = 2
            setPadding(6, 0, 6, 6)
        }
        root.addView(statusText)

        // Mic pill: tap toggles listening, drag repositions
        micPill = TextView(this).apply {
            text = "\u25CF"
            setTextColor(0xFF3DFF8C.toInt())
            textSize = 26f
            setPadding(18, 8, 18, 8)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0x1A3DFF8C.toInt())
                setStroke(2, 0xFF3DFF8C.toInt())
            }
            isClickable = true
            setOnClickListener { toggleListening() }
        }
        root.addView(micPill)

        // Speed selector: 1x / 2x / 3x, visible while a swipe is running
        speedRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, 8, 0, 0)
            visibility = View.GONE
        }
        speeds.forEach { m ->
            val chip = TextView(this).apply {
                text = "${m}x"
                setTextColor(0xFF9EA8A3.toInt())
                textSize = 13f
                setPadding(14, 4, 14, 4)
                isClickable = true
                tag = m
                setOnClickListener {
                    swipeMultiplier = m
                    renderSpeeds()
                    // Tell the accessibility service which speed to use.
                    val intent = Intent(VigilAccessibilityService.ACTION_SET_SPEED).apply {
                        putExtra(VigilAccessibilityService.EXTRA_MULTIPLIER, m)
                    }
                    sendBroadcast(intent)
                }
            }
            speedRow?.addView(chip)
        }
        root.addView(speedRow)

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            // NOT_FOCUSABLE keeps the keyboard and the app underneath usable;
            // the pill and chips are still tappable.
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = 24
            y = 220
        }

        attachDrag(root, params)

        try {
            windowManager.addView(root, params)
        } catch (_: RuntimeException) {
            stopSelf()
            return
        }
        visible = this
        listeningChanged(VigilForegroundService.isListening())
        overlayView = root
        renderListening()
        renderSpeeds()
    }

    private fun attachDrag(root: View, params: WindowManager.LayoutParams) {
        var initialX = 0
        var initialY = 0
        var touchX = 0f
        var touchY = 0f
        var dragged = false

        root.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    initialX = params.x
                    initialY = params.y
                    touchX = event.rawX
                    touchY = event.rawY
                    dragged = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - touchX
                    val dy = event.rawY - touchY
                    if (kotlin.math.abs(dx) > 12 || kotlin.math.abs(dy) > 12) dragged = true
                    params.x = initialX + dx.toInt()
                    params.y = initialY + dy.toInt()
                    runCatching { windowManager.updateViewLayout(root, params) }
                    true
                }
                else -> false
            }
        }
    }

    private fun toggleListening() {
        if (VigilForegroundService.isListening()) {
            VigilForegroundService.stopListening(this)
            return
        }
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED || VigilForegroundService.listener == null) {
            statusText?.text = "Open Vigil and allow microphone access"
            return
        }
        try {
            VigilForegroundService.startListening(this)
        } catch (_: RuntimeException) {
            statusText?.text = "Open Vigil to start listening"
        }
    }

    private fun renderListening() {
        val pill = micPill ?: return
        (pill as? TextView)?.setTextColor(if (listening) 0xFFFFC24D.toInt() else 0xFF3DFF8C.toInt())
        if (statusText != null && statusText!!.text.isNullOrEmpty()) {
            statusText!!.text = if (listening) "Listening…" else "Vigil ready"
        }
    }

    private fun renderSpeeds() {
        val row = speedRow ?: return
        for (i in 0 until row.childCount) {
            val chip = row.getChildAt(i)
            val m = chip.tag as? Int ?: continue
            val active = m == swipeMultiplier
            (chip as? TextView)?.setTextColor(if (active) 0xFF3DFF8C.toInt() else 0xFF9EA8A3.toInt())
            (chip.background as? GradientDrawable)?.apply {
                setColor(if (active) 0x263DFF8C.toInt() else 0x00000000)
                setStroke(if (active) 2 else 1, 0xFF1A1A1A.toInt())
                cornerRadius = 12f
            }
        }
    }

    /** Called by the swipe loop so the overlay can show the live speed. */
    fun showSpeeds() {
        speedRow?.visibility = View.VISIBLE
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Vigil overlay",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps the always-on voice overlay above other apps"
            setShowBadge(false)
        }
        manager?.createNotificationChannel(channel)
    }

    private fun ensureForeground() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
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
            .setContentText("Overlay active — tap the pill to talk")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setContentIntent(pending)
            .build()
    }

    private fun removeOverlay() {
        overlayView?.let { runCatching { windowManager.removeView(it) } }
        overlayView = null
        micPill = null
        speedRow = null
        statusText = null
    }
}