package com.turkbot.fg

import android.content.Context
import android.content.Intent
import android.os.Build
import android.net.TrafficStats
import android.os.Process
import android.app.Activity
import android.app.PictureInPictureParams
import android.util.Rational
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import java.util.concurrent.Executors

class TurkbotFgPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var activity: Activity? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "turkbot_fg")
        channel.setMethodCallHandler(this)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }
    override fun onDetachedFromActivityForConfigChanges() { activity = null }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }
    override fun onDetachedFromActivity() { activity = null }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                try {
                    val intent = Intent(context, TurkBotForegroundService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(intent)
                    } else {
                        context.startService(intent)
                    }
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "enterPip" -> {
                // Picture-in-picture (1.1.64): float this section
                // over other apps. Needs supportsPictureInPicture
                // on MainActivity (merged from library manifest).
                try {
                    val act = activity
                    if (act == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(false)
                    } else {
                        val params = PictureInPictureParams.Builder()
                            .setAspectRatio(Rational(9, 16))
                            .build()
                        result.success(act.enterPictureInPictureMode(params))
                    }
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "stopBackgroundEngine" -> {
                TurkBotForegroundService.stopBackgroundEngine()
                result.success(true)
            }
            "moveToBack" -> {
                result.success(activity?.moveTaskToBack(true) ?: false)
            }
            "stop" -> {
                try {
                    context.stopService(Intent(context, TurkBotForegroundService::class.java))
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "setWebViewProxy" -> {
                try {
                    val rule = call.argument<String>("rule") ?: ""
                    if (rule.isEmpty() ||
                        !WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)
                    ) {
                        result.success(false)
                    } else {
                        val config = ProxyConfig.Builder()
                            .addProxyRule(rule)
                            .addDirect()
                            .build()
                        ProxyController.getInstance().setProxyOverride(
                            config, Executors.newSingleThreadExecutor()
                        ) { }
                        result.success(true)
                    }
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "clearWebViewProxy" -> {
                try {
                    if (WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
                        ProxyController.getInstance().clearProxyOverride(
                            Executors.newSingleThreadExecutor()
                        ) { }
                    }
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "trafficCounters" -> {
                val uid = Process.myUid()
                val rx = TrafficStats.getUidRxBytes(uid)
                val tx = TrafficStats.getUidTxBytes(uid)
                if (rx == TrafficStats.UNSUPPORTED.toLong() ||
                    tx == TrafficStats.UNSUPPORTED.toLong()) {
                    result.success(null)
                } else {
                    result.success(mapOf("rx" to rx, "tx" to tx))
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}
