package com.xlapparals.stock_flow_admin

import android.os.SystemClock
import android.provider.Settings
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stockflow/offline-time")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sample" -> {
                        val boot = Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, -1)
                        result.success(mapOf("boot" to boot, "elapsed" to SystemClock.elapsedRealtime()))
                    }
                    "verify" -> {
                        fun bytes(field: String) =
                            Base64.decode(call.argument<String>(field), Base64.DEFAULT)
                        val valid = runCatching {
                            val key = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(bytes("key")))
                            Signature.getInstance("SHA256withECDSA").run {
                                initVerify(key)
                                update(bytes("payload"))
                                verify(bytes("signature"))
                            }
                        }.getOrDefault(false)
                        result.success(valid)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
