package com.turkbot.fg

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keep-alive foreground service: holds a persistent
 * low-importance notification and a partial wake lock so the
 * TurkBot process (hidden WebViews + Dart polling timers)
 * survives in background and new-message shade notifications
 * with sound can fire without opening the app.
 *
 * Honest limits: if the user force-stops the app or swipes it
 * away on an aggressive OEM build, Android may still kill the
 * process; dataSync foreground services are time-capped on
 * Android 15+. Reopening TurkBot restarts the service.
 */
class TurkBotForegroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "همگام‌سازی پس‌زمینه",
                NotificationManager.IMPORTANCE_MIN
            )
            channel.description = "TurkBot پیام‌های جدید را در پس‌زمینه بررسی می‌کند"
            channel.setShowBadge(false)
            channel.enableVibration(false)
            channel.enableLights(false)
            channel.setSound(null, null)
            manager.createNotificationChannel(channel)
            try { manager.deleteNotificationChannel("turkbot_keepalive") } catch (_: Exception) {}
        }
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = launch?.let {
            PendingIntent.getActivity(
                this, 0, it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("TurkBot فعال است")
            .setContentText("پیام‌های جدید همه اپ‌ها و ایجنت‌ها در پس‌زمینه بررسی می‌شود.")
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setPriority(Notification.PRIORITY_MIN)
            .setContentIntent(pending)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        try {
            val power = getSystemService(PowerManager::class.java)
            wakeLock = power.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "TurkBot::BackgroundSync"
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Exception) {
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_STICKY
    }

    override fun onDestroy() {
        try {
            wakeLock?.release()
        } catch (_: Exception) {
        }
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL_ID = "turkbot_keepalive_min"
        private const val NOTIFICATION_ID = 990002
    }
}
