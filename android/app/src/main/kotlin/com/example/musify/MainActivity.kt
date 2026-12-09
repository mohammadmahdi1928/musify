package com.example.musify

import android.Manifest
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.webkit.CookieManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val cookieChannel = "com.example.musify/cookies"
    private val deviceInfoChannel = "com.example.musify/device_info"
    private val linksChannelName = "com.example.musify/links"
    private var linksChannel: MethodChannel? = null
    private var pendingInitialLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureIntentLink(intent, dispatchLive = false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    1001
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIntentLink(intent, dispatchLive = true)
    }

    private fun captureIntentLink(intent: Intent?, dispatchLive: Boolean) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uriStr = intent.data?.toString() ?: return
        if (uriStr.startsWith("musify://callback")) return
        if (dispatchLive && linksChannel != null) {
            linksChannel?.invokeMethod("onLink", uriStr)
        } else {
            pendingInitialLink = uriStr
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cookieChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCookies" -> {
                        val url = call.argument<String>("url") ?: "https://open.spotify.com"
                        val manager = CookieManager.getInstance()
                        manager.setAcceptCookie(true)
                        manager.flush()
                        val cookies = manager.getCookie(url)
                        result.success(cookies)
                    }
                    "clearCookies" -> {
                        val manager = CookieManager.getInstance()
                        manager.removeAllCookies { cleared ->
                            manager.flush()
                            result.success(cleared)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceInfoChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getMemoryInfo" -> {
                        val am = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                        if (am == null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val info = ActivityManager.MemoryInfo()
                        am.getMemoryInfo(info)
                        result.success(
                            mapOf(
                                "totalMemMb" to (info.totalMem / (1024L * 1024L)).toInt(),
                                "availMemMb" to (info.availMem / (1024L * 1024L)).toInt(),
                                "lowMemory" to info.lowMemory
                            )
                        )
                    }
                    else -> result.notImplemented()
                }
            }

        linksChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, linksChannelName)
        linksChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    val link = pendingInitialLink
                    pendingInitialLink = null
                    result.success(link)
                }
                "shareText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val subject = call.argument<String>("subject")
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, text)
                        if (!subject.isNullOrBlank()) {
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                        }
                    }
                    val chooser = Intent.createChooser(sendIntent, subject ?: "Share")
                    startActivity(chooser)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
