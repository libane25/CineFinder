package com.libane25.cinefinder

import android.Manifest
import android.app.PictureInPictureParams
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

@androidx.media3.common.util.UnstableApi
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var castManager: CastManager? = null
    private val downloadActionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getStringExtra(DownloadService.EXTRA_ID)
            when (intent.action) {
                DownloadService.ACTION_PAUSE ->
                    channel?.invokeMethod("downloadPause", id)
                DownloadService.ACTION_CANCEL ->
                    channel?.invokeMethod("downloadCancel", id)
            }
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        val filter = IntentFilter().apply {
            addAction(DownloadService.ACTION_PAUSE)
            addAction(DownloadService.ACTION_CANCEL)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(downloadActionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(downloadActionReceiver, filter)
        }
    }

    override fun onDestroy() {
        try { unregisterReceiver(downloadActionReceiver) } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "cinefinder/media3",
            Media3PlayerViewFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "cinefinder/cast_button",
            CastButtonViewFactory()
        )
        castManager = CastManager(this, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cinefinder/system")
        channel!!
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTelevision" -> {
                        val uiMode = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
                        val isTv = uiMode.currentModeType ==
                            Configuration.UI_MODE_TYPE_TELEVISION ||
                            packageManager.hasSystemFeature(
                                PackageManager.FEATURE_LEANBACK)
                        result.success(isTv)
                    }
                    "getFreeBytes" -> {
                        try {
                            val stat = StatFs(Environment.getDataDirectory().path)
                            result.success(stat.availableBytes)
                        } catch (e: Exception) {
                            result.success(0L)
                        }
                    }
                    "setBrightness" -> {
                        // Negative = hand brightness back to the system
                        // (BRIGHTNESS_OVERRIDE_NONE), so the system
                        // slider works again after leaving the player.
                        val value = (call.arguments as? Number)?.toFloat() ?: -1f
                        val attrs = window.attributes
                        attrs.screenBrightness = if (value < 0f) {
                            android.view.WindowManager.LayoutParams
                                .BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            value.coerceIn(0.02f, 1f)
                        }
                        window.attributes = attrs
                        result.success(null)
                    }
                    "enterPip" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational(16, 9))
                                .build()
                            result.success(enterPictureInPictureMode(params))
                        } else {
                            result.success(false)
                        }
                    }
                    "startDownloadService" -> {
                        val uiMode2 = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
                        val onTv = uiMode2.currentModeType ==
                            Configuration.UI_MODE_TYPE_TELEVISION ||
                            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                        if (!onTv && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4201
                            )
                        }
                        val args = call.arguments as? Map<*, *>
                        val intent = Intent(this, DownloadService::class.java).apply {
                            putExtra(DownloadService.EXTRA_ID, args?.get("id")?.toString())
                            putExtra("title", args?.get("title")?.toString())
                            putExtra("text", args?.get("text")?.toString())
                            putExtra("percent", (args?.get("percent") as? Number)?.toInt() ?: -1)
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                        } catch (_: Exception) {
                            // TV / restricted background: download continues
                            // in-process without the service.
                        }
                        result.success(null)
                    }
                    "openUrl" -> {
                        // Update-notifier download link. Some TV boxes
                        // have no browser: report false so Dart can
                        // fall back to copying the link.
                        val url = call.arguments as? String
                        var opened = false
                        if (!url.isNullOrEmpty()) {
                            try {
                                startActivity(Intent(
                                    Intent.ACTION_VIEW,
                                    android.net.Uri.parse(url)
                                ))
                                opened = true
                            } catch (_: Exception) {
                                opened = false
                            }
                        }
                        result.success(opened)
                    }
                    "stopDownloadService" -> {
                        stopService(Intent(this, DownloadService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
