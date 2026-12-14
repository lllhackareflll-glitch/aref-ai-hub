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
import android.app.AlarmManager
import android.content.Context
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.FlutterInjector

/**
 * Keep-alive foreground service: holds a persistent
 * low-importance notification so the TurkBot process
 * (hidden WebViews + Dart polling timers) survives in
 * background and new-message shade notifications with
 * sound can fire without opening the app.
 *
 * 1.1.69 heat fix: NO partial wake lock. The permanent
 * PARTIAL_WAKE_LOCK kept the CPU awake 24/7 and heated
 * Aref's phone (23:49 live report). The FGS alone keeps
 * the process alive; in deep Doze probes may be deferred
 * until the next wake window — bridge notifications from
 * the sites themselves still fire when delivered.
 *
 * Honest limits: if the user force-stops the app or swipes it
 * away on an aggressive OEM build, Android may still kill the
 * process; dataSync foreground services are time-capped on
 * Android 15+. Reopening TurkBot restarts the service.
 */
class TurkBotForegroundService : Service() {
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
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 1.1.75: after swipe-away/boot the Dart engine is
        // dead; FGS alone cannot probe. Start the background
        // Flutter engine (backgroundSyncMain) in this service.
        if (intent?.getBooleanExtra(EXTRA_BG, false) == true) {
            startBackgroundEngine(applicationContext)
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiped away: restart ourselves + bg engine shortly.
        try {
            val restart = Intent(applicationContext, TurkBotForegroundService::class.java)
                .putExtra(EXTRA_BG, true)
            val pending = PendingIntent.getService(
                applicationContext, 7, restart,
                PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE
            )
            val alarm = getSystemService(AlarmManager::class.java)
            alarm.set(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + 1000, pending
            )
        } catch (_: Exception) {}
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL_ID = "turkbot_keepalive_min"
        private const val NOTIFICATION_ID = 990002
        const val EXTRA_BG = "turkbot_bg_engine"
        private var bgEngine: FlutterEngine? = null

        fun startBackgroundEngine(context: Context) {
            if (bgEngine != null) return
            try {
                val engine = FlutterEngine(context)
                val bundle = FlutterInjector.instance().flutterLoader()
                    .findAppBundlePath()
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(bundle, "backgroundSyncMain")
                )
                bgEngine = engine
            } catch (_: Exception) {}
        }

        fun stopBackgroundEngine() {
            try { bgEngine?.destroy() } catch (_: Exception) {}
            bgEngine = null
        }
    }
}
