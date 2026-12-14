package org.kotoha.app

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class DraftCipherPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        channel = MethodChannel(
            messenger, "org.kotoha.app/draft_cipher", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "seal" -> result.success(crypt(call, Cipher.ENCRYPT_MODE))
                        "open" -> result.success(crypt(call, Cipher.DECRYPT_MODE))
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("operation_failed", null, null)
                }
            }
        }
    }

    private fun crypt(call: MethodCall, mode: Int): ByteArray? {
        val key = requireNotNull(call.argument<ByteArray>("key"))
        try {
            val nonce = requireNotNull(call.argument<ByteArray>("nonce"))
            val aad = requireNotNull(call.argument<ByteArray>("aad"))
            val decrypt = mode == Cipher.DECRYPT_MODE
            val field = if (decrypt) "ciphertextWithTag" else "plaintext"
            val input = requireNotNull(call.argument<ByteArray>(field))
            require(key.size == 32 && nonce.size == 12 && (!decrypt || input.size >= 16))
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            cipher.updateAAD(aad)
            return try {
                cipher.doFinal(input)
            } catch (failure: AEADBadTagException) {
                if (!decrypt) throw failure
                null
            }
        } finally {
            key.fill(0)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
