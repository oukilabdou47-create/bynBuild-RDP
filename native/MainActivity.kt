package com.abdou.keymapper

import android.content.Intent
import android.provider.Settings
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val sp = getSharedPreferences("km", MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "km").setMethodCallHandler { call, result ->
            when (call.method) {
                "isEnabled" -> result.success(KeyService.inst != null)
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "save" -> {
                    sp.edit().putString("cfg", call.arguments as String).apply()
                    KeyService.inst?.reload()
                    result.success(null)
                }
                "load" -> result.success(sp.getString("cfg", null))
                "getActive" -> result.success(sp.getBoolean("active", true))
                "setActive" -> {
                    sp.edit().putBoolean("active", call.arguments as Boolean).apply()
                    KeyService.inst?.reload()
                    result.success(null)
                }
                "getFloat" -> result.success(sp.getBoolean("float", false))
                "setFloat" -> {
                    sp.edit().putBoolean("float", call.arguments as Boolean).apply()
                    KeyService.inst?.reload()
                    result.success(null)
                }
                "getStr" -> result.success(sp.getString(call.arguments as String, null))
                "putStr" -> {
                    val a = call.arguments as Map<*, *>
                    sp.edit().putString(a["k"] as String, a["v"] as String).apply()
                    result.success(null)
                }
                "startCapture" -> {
                    val s = KeyService.inst
                    if (s == null) {
                        result.error("NO_SERVICE", "service off", null)
                    } else {
                        pending?.success(null)
                        pending = result
                        s.capture = { code ->
                            val r = pending
                            pending = null
                            r?.success(
                                mapOf(
                                    "code" to code,
                                    "name" to KeyEvent.keyCodeToString(code).removePrefix("KEYCODE_")
                                )
                            )
                        }
                    }
                }
                "cancelCapture" -> {
                    KeyService.inst?.capture = null
                    pending?.success(null)
                    pending = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
