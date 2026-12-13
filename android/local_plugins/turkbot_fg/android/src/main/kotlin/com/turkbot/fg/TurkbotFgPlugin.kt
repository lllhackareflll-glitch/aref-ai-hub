package com.turkbot.fg

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import java.util.concurrent.Executors

class TurkbotFgPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "turkbot_fg")
        channel.setMethodCallHandler(this)
    }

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
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}
