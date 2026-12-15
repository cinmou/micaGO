package com.micago.message.mica_go

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import android.util.Base64
import android.util.Log
import com.google.crypto.tink.apps.fixed_webpush.WebPushHybridDecrypt
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import java.io.File
import java.io.Serializable
import java.math.BigInteger
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.unifiedpush.android.connector.FailedReason
import org.unifiedpush.android.connector.MessagingReceiver
import org.unifiedpush.android.connector.UnifiedPush
import org.unifiedpush.android.connector.data.PublicKeySet
import org.unifiedpush.android.connector.data.PushEndpoint
import org.unifiedpush.android.connector.data.PushMessage
import org.unifiedpush.android.connector.keys.DefaultKeyManager
import org.unifiedpush.android.connector.keys.KeyManager
import org.unifiedpush.flutter.connector.Call
import org.unifiedpush.flutter.connector.PLUGIN_ARG_ENDPOINT_KEY_AUTH
import org.unifiedpush.flutter.connector.PLUGIN_ARG_ENDPOINT_KEY_PUBKEY
import org.unifiedpush.flutter.connector.PLUGIN_ARG_ENDPOINT_TEMP
import org.unifiedpush.flutter.connector.PLUGIN_ARG_ENDPOINT_URL
import org.unifiedpush.flutter.connector.PLUGIN_ARG_INSTANCE
import org.unifiedpush.flutter.connector.PLUGIN_ARG_MESSAGE_CONTENT
import org.unifiedpush.flutter.connector.PLUGIN_ARG_MESSAGE_DECRYPTED
import org.unifiedpush.flutter.connector.PLUGIN_ARG_REASON
import org.unifiedpush.flutter.connector.PLUGIN_CALL_MESSAGE
import org.unifiedpush.flutter.connector.PLUGIN_CALL_NEW_ENDPOINT
import org.unifiedpush.flutter.connector.PLUGIN_CALL_REGISTRATION_FAILED
import org.unifiedpush.flutter.connector.PLUGIN_CALL_TEMP_UNAVAILABLE
import org.unifiedpush.flutter.connector.PLUGIN_CALL_UNREGISTERED
import org.unifiedpush.flutter.connector.Plugin

/**
 * UnifiedPush [KeyManager] that preserves [DefaultKeyManager] (AndroidKeyStore)
 * on healthy devices, and seamlessly uses app-private software WebPush keys on
 * devices running software-credential compatibility mode (where AndroidKeyStore
 * is broken) or when AndroidKeyStore throws during key operations.
 */
class MicaGoPushKeyManager(context: Context) : KeyManager {
    private val appContext = context.applicationContext
    private val hardware by lazy { DefaultKeyManager(appContext) }
    private val software by lazy { SoftwareWebPushKeyManager(appContext) }

    private fun preferSoftware(): Boolean =
        File(appContext.noBackupFilesDir, SOFTWARE_CREDENTIAL_FILE).exists() ||
            File(appContext.noBackupFilesDir, SOFTWARE_WEBPUSH_KEYS_FILE).exists()

    override fun decrypt(instance: String, sealed: ByteArray): ByteArray? {
        if (preferSoftware()) {
            return software.decrypt(instance, sealed)
        }
        return try {
            hardware.decrypt(instance, sealed)
        } catch (error: Throwable) {
            Log.w(TAG, "Hardware WebPush decrypt failed; falling back to software keys", error)
            software.decrypt(instance, sealed)
        }
    }

    override fun generate(instance: String) {
        if (preferSoftware()) {
            software.generate(instance)
            return
        }
        try {
            hardware.generate(instance)
        } catch (error: Throwable) {
            Log.w(TAG, "Hardware WebPush keygen failed; falling back to software keys", error)
            software.generate(instance)
        }
    }

    override fun getPublicKeySet(instance: String): PublicKeySet? {
        if (preferSoftware()) {
            return software.getPublicKeySet(instance)
        }
        return try {
            hardware.getPublicKeySet(instance)
        } catch (error: Throwable) {
            Log.w(TAG, "Hardware WebPush public key read failed; falling back to software keys", error)
            software.getPublicKeySet(instance)
        }
    }

    override fun exists(instance: String): Boolean {
        if (preferSoftware()) {
            return software.exists(instance)
        }
        return try {
            hardware.exists(instance)
        } catch (error: Throwable) {
            Log.w(TAG, "Hardware WebPush exists check failed; falling back to software keys", error)
            software.exists(instance)
        }
    }

    override fun delete(instance: String) {
        software.delete(instance)
        if (!File(appContext.noBackupFilesDir, SOFTWARE_CREDENTIAL_FILE).exists()) {
            try {
                hardware.delete(instance)
            } catch (error: Throwable) {
                Log.w(TAG, "Hardware WebPush delete failed", error)
            }
        }
    }

    companion object {
        private const val TAG = "MicaGoPushKeyManager"
        private const val SOFTWARE_CREDENTIAL_FILE = "micago_credentials_v1"
        private const val SOFTWARE_WEBPUSH_KEYS_FILE = "micago_webpush_keys_v1"

        fun register(context: Context, instance: String, vapid: String?) {
            val appContext = context.applicationContext
            UnifiedPush.register(
                context = appContext,
                instance = instance,
                messageForDistributor = null,
                vapid = vapid,
                keyManager = MicaGoPushKeyManager(appContext),
            )
        }

        fun unregister(context: Context, instance: String) {
            val appContext = context.applicationContext
            UnifiedPush.unregister(
                context = appContext,
                instance = instance,
                keyManager = MicaGoPushKeyManager(appContext),
            )
        }
    }
}

/**
 * Software-backed RFC 8291 WebPush key manager stored atomically in app-private
 * no-backup storage so broken-KeyStore ROMs can still use UnifiedPush
 * (including Google Play Web Push and ntfy).
 */
private class SoftwareWebPushKeyManager(context: Context) : KeyManager {
    private val file = AtomicFile(File(context.noBackupFilesDir, "micago_webpush_keys_v1"))

    private data class StoredKeys(
        val auth: ByteArray,
        val keyPair: KeyPair,
        val publicKeySet: PublicKeySet,
    )

    override fun decrypt(instance: String, sealed: ByteArray): ByteArray? {
        val keys = loadEntry(instance) ?: return null
        val decryptor = WebPushHybridDecrypt.Builder()
            .withAuthSecret(keys.auth)
            .withRecipientPublicKey(keys.keyPair.public as ECPublicKey)
            .withRecipientPrivateKey(keys.keyPair.private as ECPrivateKey)
            .build()
        return decryptor.decrypt(sealed, null)
    }

    override fun generate(instance: String) {
        synchronized(LOCK) {
            val kpg = KeyPairGenerator.getInstance("EC")
            kpg.initialize(ECGenParameterSpec("secp256r1"))
            val pair = kpg.generateKeyPair()
            val ecPub = pair.public as ECPublicKey
            val auth = ByteArray(16).also { SecureRandom().nextBytes(it) }
            val entry = JSONObject().apply {
                put("pub", b64UrlEncode(ecPub.encoded))
                put("priv", b64UrlEncode(pair.private.encoded))
                put("p256dh", b64UrlEncode(encodeUncompressedP256(ecPub)))
                put("auth", b64UrlEncode(auth))
            }
            val root = readAllUnlocked()
            root.put(instance, entry)
            writeAllUnlocked(root)
        }
    }

    override fun getPublicKeySet(instance: String): PublicKeySet? =
        loadEntry(instance)?.publicKeySet

    override fun exists(instance: String): Boolean =
        loadEntry(instance) != null

    override fun delete(instance: String) {
        synchronized(LOCK) {
            if (!file.baseFile.exists() && !File("${file.baseFile}.bak").exists()) return
            val root = readAllUnlocked()
            if (root.remove(instance) != null) {
                if (root.length() == 0) {
                    file.delete()
                } else {
                    writeAllUnlocked(root)
                }
            }
        }
    }

    private fun loadEntry(instance: String): StoredKeys? {
        synchronized(LOCK) {
            val entry = readAllUnlocked().optJSONObject(instance) ?: return null
            return try {
                val pubBytes = b64UrlDecode(entry.getString("pub"))
                val privBytes = b64UrlDecode(entry.getString("priv"))
                val p256dh = entry.getString("p256dh")
                val authB64 = entry.getString("auth")
                val authBytes = b64UrlDecode(authB64)
                val kf = KeyFactory.getInstance("EC")
                val pub = kf.generatePublic(X509EncodedKeySpec(pubBytes)) as ECPublicKey
                val priv = kf.generatePrivate(PKCS8EncodedKeySpec(privBytes)) as ECPrivateKey
                StoredKeys(
                    auth = authBytes,
                    keyPair = KeyPair(pub, priv),
                    publicKeySet = PublicKeySet(pubKey = p256dh, auth = authB64),
                )
            } catch (error: Exception) {
                Log.w(TAG, "Corrupt software WebPush keys for $instance", error)
                null
            }
        }
    }

    private fun readAllUnlocked(): JSONObject {
        if (!file.baseFile.exists() && !File("${file.baseFile}.bak").exists()) {
            return JSONObject()
        }
        return try {
            JSONObject(String(file.readFully(), Charsets.UTF_8))
        } catch (error: Exception) {
            Log.w(TAG, "Resetting unreadable software WebPush key store", error)
            JSONObject()
        }
    }

    private fun writeAllUnlocked(root: JSONObject) {
        val bytes = root.toString().toByteArray(Charsets.UTF_8)
        val stream = file.startWrite()
        try {
            stream.write(bytes)
            file.finishWrite(stream)
        } catch (error: Exception) {
            file.failWrite(stream)
            throw error
        }
    }

    private fun encodeUncompressedP256(pub: ECPublicKey): ByteArray {
        val out = ByteArray(65)
        out[0] = 0x04
        writeUnsigned32(pub.w.affineX, out, 1)
        writeUnsigned32(pub.w.affineY, out, 33)
        return out
    }

    private fun writeUnsigned32(value: BigInteger, dest: ByteArray, offset: Int) {
        val raw = value.toByteArray()
        val srcStart = if (raw.size > 32 && raw[0] == 0.toByte()) raw.size - 32 else 0
        val copyLen = minOf(32, raw.size - srcStart)
        System.arraycopy(raw, srcStart, dest, offset + (32 - copyLen), copyLen)
    }

    private fun b64UrlEncode(bytes: ByteArray): String =
        Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

    private fun b64UrlDecode(text: String): ByteArray =
        Base64.decode(text, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

    companion object {
        private const val TAG = "SoftwareWebPushKeys"
        private val LOCK = Any()
    }
}

/**
 * Custom [MessagingReceiver] with default priority (0 > connector's -500 so the
 * connector's internal receiver yields automatically) that injects
 * [MicaGoPushKeyManager] for both endpoint public keys and incoming WebPush
 * payload decryption, then forwards events to `unifiedpush_android`'s [Plugin].
 */
class MicaGoUnifiedPushReceiver : MessagingReceiver() {
    override fun getKeyManager(context: Context): KeyManager =
        MicaGoPushKeyManager(context)

    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        executor.execute {
            try {
                super.onReceive(context, intent)
            } catch (error: Throwable) {
                Log.e(TAG, "Failed handling UnifiedPush broadcast", error)
            } finally {
                pending.finish()
            }
        }
    }

    override fun onMessage(context: Context, message: PushMessage, instance: String) {
        emit(
            context,
            PLUGIN_CALL_MESSAGE,
            mapOf(
                PLUGIN_ARG_INSTANCE to instance,
                PLUGIN_ARG_MESSAGE_CONTENT to message.content,
                PLUGIN_ARG_MESSAGE_DECRYPTED to message.decrypted,
            ),
        )
    }

    override fun onNewEndpoint(context: Context, endpoint: PushEndpoint, instance: String) {
        emit(
            context,
            PLUGIN_CALL_NEW_ENDPOINT,
            mapOf(
                PLUGIN_ARG_INSTANCE to instance,
                PLUGIN_ARG_ENDPOINT_URL to endpoint.url,
                PLUGIN_ARG_ENDPOINT_KEY_PUBKEY to endpoint.pubKeySet?.pubKey,
                PLUGIN_ARG_ENDPOINT_KEY_AUTH to endpoint.pubKeySet?.auth,
                PLUGIN_ARG_ENDPOINT_TEMP to endpoint.temporary,
            ),
        )
    }

    override fun onRegistrationFailed(context: Context, reason: FailedReason, instance: String) {
        emit(
            context,
            PLUGIN_CALL_REGISTRATION_FAILED,
            mapOf(
                PLUGIN_ARG_INSTANCE to instance,
                PLUGIN_ARG_REASON to reason.name,
            ),
        )
    }

    override fun onUnregistered(context: Context, instance: String) {
        emit(
            context,
            PLUGIN_CALL_UNREGISTERED,
            mapOf(PLUGIN_ARG_INSTANCE to instance),
        )
    }

    override fun onTempUnavailable(context: Context, instance: String) {
        emit(
            context,
            PLUGIN_CALL_TEMP_UNAVAILABLE,
            mapOf(PLUGIN_ARG_INSTANCE to instance),
        )
    }

    private fun emit(context: Context, method: String, data: Map<String, Serializable?>) {
        ensureBackgroundEngine(context.applicationContext)
        CoroutineScope(Plugin.dispatcher).launch {
            Plugin.calls.emit(Call(method, data))
            coroutineContext.cancel()
        }
    }

    private fun ensureBackgroundEngine(appContext: Context) {
        if (Plugin.count > 0) return
        val latch = CountDownLatch(1)
        mainHandler.post {
            try {
                synchronized(engineLock) {
                    if (Plugin.count == 0 && backgroundEngine == null) {
                        val engine = FlutterEngine(appContext).apply {
                            localizationPlugin.sendLocalesToFlutter(
                                appContext.resources.configuration,
                            )
                            dartExecutor.executeDartEntrypoint(
                                DartExecutor.DartEntrypoint.createDefault(),
                                listOf("--unifiedpush-bg"),
                            )
                        }
                        val registry = engine.plugins
                        (registry.get(Plugin::class.java) as? Plugin)
                            ?: Plugin().also { registry.add(it) }
                        backgroundEngine = engine
                    }
                }
            } catch (error: Throwable) {
                Log.e(TAG, "Failed starting background FlutterEngine for UnifiedPush", error)
            } finally {
                latch.countDown()
            }
        }
        latch.await(5, TimeUnit.SECONDS)
    }

    companion object {
        private const val TAG = "MicaGoUPReceiver"
        private val executor = Executors.newSingleThreadExecutor()
        private val mainHandler = Handler(Looper.getMainLooper())
        private val engineLock = Any()
        @Volatile
        private var backgroundEngine: FlutterEngine? = null
    }
}
