package org.kotoha.app

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import javax.crypto.Cipher

class DraftCipherPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null
    private val cipher = DraftCipher()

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
            return if (decrypt) {
                cipher.open(key, nonce, aad, input)
            } else {
                cipher.seal(key, nonce, aad, input)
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
