package com.xlapparals.stock_flow_admin

import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.os.storage.StorageManager
import android.provider.Settings
import android.util.Base64
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyStore
import java.security.Signature
import java.security.spec.X509EncodedKeySpec

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "stockflow/image-storage",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result ->
                if (call.method != "availableBytes") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val actual = filesDir.usableSpace
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    result.success(actual)
                    return@setMethodCallHandler
                }
                val available = runCatching {
                    val storage = getSystemService(StorageManager::class.java)
                    minOf(actual, storage.getAllocatableBytes(storage.getUuidForPath(filesDir)))
                }.getOrDefault(actual)
                result.success(available)
            }
        MethodChannel(messenger, "stockflow/offline-material",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "read" -> result.success(readSecureMaterial(
                            "device" to "stockflow.offline-installation",
                            "anchor" to "stockflow.offline-catalogue-anchor"
                        ))
                        "readOrderStoreKey" -> result.success(readSecureMaterial(
                            "key" to "stockflow.customer-directory-key"
                        )["key"])
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("OFFLINE_MATERIAL_UNAVAILABLE", null, null)
                }
            }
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

    // Read retained-store material from the existing flutter_secure_storage 9.x
    // file. Keep these identifiers in sync with the pinned Android provider.
    // Reopen the encrypted store on each batch so Android still enforces key
    // availability. Session writes, issuer pinning and migrations stay with
    // the existing plugin.
    private fun readSecureMaterial(vararg fields: Pair<String, String>): Map<String, String?> {
        val context = applicationContext
        val name = "FlutterSecureStorage"
        val raw = context.getSharedPreferences(name, Context.MODE_PRIVATE)
        if (raw.all.isEmpty()) return emptyMap()
        // This reader must not initialize or repair stored keysets.
        check(raw.contains("__androidx_security_crypto_encrypted_prefs_key_keyset__") &&
            raw.contains("__androidx_security_crypto_encrypted_prefs_value_keyset__"))
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        check(keyStore.containsAlias(MasterKey.DEFAULT_MASTER_KEY_ALIAS))
        val preferences = EncryptedSharedPreferences.create(
            name, MasterKey.DEFAULT_MASTER_KEY_ALIAS, context,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
        val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg_"
        return fields.associate { (field, key) ->
            field to preferences.getString(prefix + key, null)
        }
    }
}
