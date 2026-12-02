package org.kotoha.app

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class ProtectedKeyPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        val file = AndroidProtectedKeyFile(File(binding.applicationContext.applicationInfo.dataDir))
        val cipher = AndroidKeyCipher()
        channel = MethodChannel(
            messenger, "org.kotoha/protected_key", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                val method = call.method
                try {
                    when (method) {
                        "protect" -> result.success(cipher.protect(call.arguments as ByteArray))
                        "unprotect" -> result.success(cipher.unprotect(call.arguments as ByteArray))
                        "read" -> {
                            require(call.arguments == null)
                            result.success(file.read())
                        }
                        "create" -> {
                            file.create(call.arguments as ByteArray)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (failure: KeyFileFailure) {
                    result.error(failure.code, null, null)
                } catch (_: Exception) {
                    result.error("operation_failed", null, null)
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}

// Only tests supply another alias. Production has a single writer in the
// default app process; no channel caller can choose an alias.
internal class AndroidKeyCipher(private val alias: String = "org.kotoha.app.protected_key.aes.v1") {
    companion object {
        private const val PROVIDER = "AndroidKeyStore"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val VERSION: Byte = 1
        private const val HEADER_BYTES = 2
        private const val NONCE_BYTES = 12
        private const val TAG_BITS = 128
        private const val MAX_KEY_BYTES = 255 // u8 plaintext length field
        private const val OVERHEAD = HEADER_BYTES + NONCE_BYTES + TAG_BITS / 8
        const val MAX_FRAME_BYTES = OVERHEAD + MAX_KEY_BYTES
        private val aliasLock = Any()

        fun validFrame(bytes: ByteArray, start: Int): Boolean {
            val length = bytes.size - start - OVERHEAD
            return length in 1..MAX_KEY_BYTES && bytes[start] == VERSION &&
                (bytes[start + 1].toInt() and 0xff) == length
        }
    }

    // AOSP's generator can replace an existing alias. Serialize the complete
    // check/get/generate sequence across engines, not just within a channel.
    private fun key(create: Boolean): SecretKey = synchronized(aliasLock) {
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        val present = store.containsAlias(alias)
        // Read even when containsAlias reports false; a getKey error is not absence.
        val existing = store.getKey(alias, null)
        if (present || existing != null) {
            check(existing is SecretKey && existing.algorithm == KeyProperties.KEY_ALGORITHM_AES)
            return@synchronized existing
        }
        check(create) // unprotect never generates, even if the alias is missing
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        generator.init(
            KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        generator.generateKey()
    }

    fun protect(bytes: ByteArray): ByteArray {
        require(bytes.size in 1..MAX_KEY_BYTES)
        val input = bytes.copyOf()
        try {
            val header = byteArrayOf(VERSION, input.size.toByte())
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
            val nonce = cipher.iv
            check(nonce.size == NONCE_BYTES)
            cipher.updateAAD(header)
            val encrypted = cipher.doFinal(input)
            check(encrypted.size == input.size + TAG_BITS / 8)
            return header + nonce + encrypted
        } finally {
            input.fill(0)
        }
    }

    fun unprotect(bytes: ByteArray): ByteArray {
        require(bytes.size <= MAX_FRAME_BYTES)
        val frame = bytes.copyOf()
        require(validFrame(frame, 0))
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(
            Cipher.DECRYPT_MODE,
            key(create = false),
            GCMParameterSpec(TAG_BITS, frame, HEADER_BYTES, NONCE_BYTES),
        )
        cipher.updateAAD(frame, 0, HEADER_BYTES)
        val offset = HEADER_BYTES + NONCE_BYTES
        return cipher.doFinal(frame, offset, frame.size - offset)
    }
}
