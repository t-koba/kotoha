package org.kotoha.app

import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

// Native JCE AES-256/GCM helper runtime backing the emulator instrumentation
// slice. DraftCipherPlugin delegates its seal/open calls to this same
// implementation, and the android-draft-cipher instrumentation suite exercises
// it directly on the API-35 emulator. This covers the helper runtime only:
// not MethodChannel end-to-end behavior, physical devices, or app restarts.
internal class DraftCipher {
    companion object {
        const val KEY_BYTES = 32
        const val NONCE_BYTES = 12
        const val TAG_BITS = 128
        const val TAG_BYTES = TAG_BITS / 8
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
    }

    fun seal(key: ByteArray, nonce: ByteArray, aad: ByteArray, plaintext: ByteArray): ByteArray {
        require(key.size == KEY_BYTES)
        require(nonce.size == NONCE_BYTES)
        val keyCopy = key.copyOf()
        val nonceCopy = nonce.copyOf()
        val aadCopy = aad.copyOf()
        val inputCopy = plaintext.copyOf()
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.ENCRYPT_MODE, SecretKeySpec(keyCopy, "AES"), GCMParameterSpec(TAG_BITS, nonceCopy),
            )
            cipher.updateAAD(aadCopy)
            return cipher.doFinal(inputCopy)
        } finally {
            keyCopy.fill(0)
            nonceCopy.fill(0)
            aadCopy.fill(0)
            inputCopy.fill(0)
        }
    }

    fun open(key: ByteArray, nonce: ByteArray, aad: ByteArray, ciphertextWithTag: ByteArray): ByteArray? {
        require(key.size == KEY_BYTES)
        require(nonce.size == NONCE_BYTES)
        require(ciphertextWithTag.size >= TAG_BYTES)
        val keyCopy = key.copyOf()
        val nonceCopy = nonce.copyOf()
        val aadCopy = aad.copyOf()
        val inputCopy = ciphertextWithTag.copyOf()
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE, SecretKeySpec(keyCopy, "AES"), GCMParameterSpec(TAG_BITS, nonceCopy),
            )
            cipher.updateAAD(aadCopy)
            return try {
                cipher.doFinal(inputCopy)
            } catch (failure: AEADBadTagException) {
                null
            }
        } finally {
            keyCopy.fill(0)
            nonceCopy.fill(0)
            aadCopy.fill(0)
            inputCopy.fill(0)
        }
    }
}
