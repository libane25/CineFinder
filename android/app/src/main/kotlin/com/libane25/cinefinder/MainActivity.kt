package com.libane25.cinefinder

import android.app.PictureInPictureParams
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cinefinder/system")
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
                        val value = (call.arguments as? Number)?.toFloat() ?: -1f
                        val attrs = window.attributes
                        attrs.screenBrightness = value.coerceIn(0.02f, 1f)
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
                    else -> result.notImplemented()
                }
            }
    }
}
