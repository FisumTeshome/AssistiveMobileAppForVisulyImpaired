package com.guidesight.guidesight

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SmsManager
import android.view.KeyEvent
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val hardwareKeyChannelName = "guidesight/hardware_keys"
    private val sosChannelName = "guidesight/sos"

    private var hardwareKeyChannel: MethodChannel? = null
    private var interceptVolumeKeys: Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        hardwareKeyChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            hardwareKeyChannelName,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setInterceptVolumeKeys" -> {
                        interceptVolumeKeys = call.argument<Boolean>("enabled") ?: false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            sosChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "sendDirectSms" -> {
                    val phone = call.argument<String>("phone") ?: ""
                    val message = call.argument<String>("message") ?: ""
                    if (phone.isBlank() || message.isBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.SEND_SMS,
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!granted) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val smsManager = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            applicationContext.getSystemService(SmsManager::class.java)
                        } else {
                            @Suppress("DEPRECATION")
                            SmsManager.getDefault()
                        }
                        val parts = smsManager.divideMessage(message)
                        smsManager.sendMultipartTextMessage(phone, null, parts, null, null)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SMS_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (interceptVolumeKeys) {
            when (keyCode) {
                KeyEvent.KEYCODE_VOLUME_UP -> {
                    hardwareKeyChannel?.invokeMethod("onVolumeKey", "up")
                    return true
                }
                KeyEvent.KEYCODE_VOLUME_DOWN -> {
                    hardwareKeyChannel?.invokeMethod("onVolumeKey", "down")
                    return true
                }
            }
        }
        return super.onKeyDown(keyCode, event)
    }
}
