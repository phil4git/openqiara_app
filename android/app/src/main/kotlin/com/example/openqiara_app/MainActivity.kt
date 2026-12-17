package com.example.openqiara_app

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val MONITOR_CHANNEL = "openqiara/monitor_service"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MONITOR_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start", "update" -> {
                        val title = call.argument<String>("title") ?: "OpenQiara"
                        val text = call.argument<String>("text") ?: "Surveillance active"
                        try {
                            val intent = Intent(this, OpenQiaraMonitorService::class.java).apply {
                                action = OpenQiaraMonitorService.ACTION_START_OR_UPDATE
                                putExtra(OpenQiaraMonitorService.EXTRA_TITLE, title)
                                putExtra(OpenQiaraMonitorService.EXTRA_TEXT, text)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("FGS_ERROR", e.message, null)
                        }
                    }

                    "stop" -> {
                        try {
                            val intent = Intent(this, OpenQiaraMonitorService::class.java).apply {
                                action = OpenQiaraMonitorService.ACTION_STOP
                            }
                            stopService(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("FGS_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }
}
