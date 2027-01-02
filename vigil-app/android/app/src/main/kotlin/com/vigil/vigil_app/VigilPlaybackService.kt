package com.vigil.vigil_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder

/** Independent of the wake-word microphone and its permission. */
class VigilPlaybackService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop") {
            VigilMedia.stop()
            stopSelf()
            return START_NOT_STICKY
        }
        val channel = "vigil_music"
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(channel, "Music", NotificationManager.IMPORTANCE_LOW))
        val stop = PendingIntent.getService(this, 0,
            Intent(this, VigilPlaybackService::class.java).setAction("stop"), PendingIntent.FLAG_IMMUTABLE)
        val notification = Notification.Builder(this, channel)
            .setContentTitle("Vigil music").setSmallIcon(android.R.drawable.ic_media_play)
            .addAction(Notification.Action.Builder(android.R.drawable.ic_media_pause, "Stop", stop).build())
            .setOngoing(true).build()
        startForeground(5722, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        if (VigilMedia.status()["playing"] != true) stopSelf(startId)
        return START_NOT_STICKY
    }
}
