package com.turkbot.fg

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/** 1.1.75: restart background sync after reboot / update. */
class TurkBotBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        try {
            val svc = Intent(context, TurkBotForegroundService::class.java)
                .putExtra(TurkBotForegroundService.EXTRA_BG, true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(svc)
            } else {
                context.startService(svc)
            }
        } catch (_: Exception) {}
    }
}
