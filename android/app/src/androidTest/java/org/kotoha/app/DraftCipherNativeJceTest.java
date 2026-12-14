package org.kotoha.app;

import android.test.InstrumentationTestCase;
import java.util.Arrays;

// Native JCE AES-256/GCM helper runtime coverage on the API-35 emulator.
// Exercises the same DraftCipher implementation that DraftCipherPlugin calls,
// directly and synchronously: not a MethodChannel end-to-end test, not a
// physical-device test, and not an app-restart workflow.
public final class DraftCipherNativeJceTest extends InstrumentationTestCase {
    // All-zero AES-256/GCM answer: 32-byte zero key, 12-byte zero nonce, empty
    // AAD, 16-byte zero plaintext. Ciphertext (16 bytes) followed by tag.
    private static final String ZERO_VECTOR_CIPHERTEXT_WITH_TAG_HEX =
        "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919";

    @Override public void runBare() throws Throwable {
        try {
            super.runBare();
        } catch (Exception ignored) {
            fail("Unexpected draft cipher native test failure");
        }
    }

    public void testNistAes256GcmKnownVector() throws Exception {
        DraftCipher cipher = new DraftCipher();
        byte[] key = new byte[32];
        byte[] nonce = new byte[12];
        byte[] aad = new byte[0];
        byte[] plaintext = new byte[16];
        byte[] expected = fromHex(ZERO_VECTOR_CIPHERTEXT_WITH_TAG_HEX);
        assertEquals(32, expected.length);
        byte[] sealed = cipher.seal(key, nonce, aad, plaintext);
        assertTrue(Arrays.equals(expected, sealed));
        assertTrue(Arrays.equals(plaintext, cipher.open(key, nonce, aad, sealed)));
    }

    public void testRoundTripSealThenOpen() throws Exception {
        DraftCipher cipher = new DraftCipher();
        byte[] key = sequence(32, 1, 1);
        byte[] nonce = sequence(12, 101, 1);
        byte[] aad = sequence(8, 7, 7);
        // Twenty bytes cross one block boundary.
        byte[] plaintext = sequence(20, 5, 3);
        byte[] sealed = cipher.seal(key, nonce, aad, plaintext);
        assertEquals(plaintext.length + 16, sealed.length);
        // A fixed nonce seals deterministically.
        assertTrue(Arrays.equals(sealed, cipher.seal(key, nonce, aad, plaintext)));
        assertTrue(Arrays.equals(plaintext, cipher.open(key, nonce, aad, sealed)));
        // Empty plaintext seals to the bare tag and still round-trips.
        byte[] emptySealed = cipher.seal(key, nonce, aad, new byte[0]);
        assertEquals(16, emptySealed.length);
        byte[] emptyOpened = cipher.open(key, nonce, aad, emptySealed);
        assertNotNull(emptyOpened);
        assertEquals(0, emptyOpened.length);
    }

    public void testOpenRejectsWrongKeyAadAndTamperedTag() throws Exception {
        DraftCipher cipher = new DraftCipher();
        byte[] key = sequence(32, 2, 1);
        byte[] nonce = sequence(12, 41, 1);
        byte[] aad = sequence(8, 9, 5);
        byte[] plaintext = sequence(16, 3, 11);
        byte[] sealed = cipher.seal(key, nonce, aad, plaintext);

        byte[] wrongKey = key.clone();
        wrongKey[0] ^= 1;
        assertNull(cipher.open(wrongKey, nonce, aad, sealed));

        byte[] wrongAad = aad.clone();
        wrongAad[0] ^= 1;
        assertNull(cipher.open(key, nonce, wrongAad, sealed));

        byte[] tamperedBody = sealed.clone();
        tamperedBody[0] ^= 1;
        assertNull(cipher.open(key, nonce, aad, tamperedBody));

        byte[] tamperedTag = sealed.clone();
        tamperedTag[tamperedTag.length - 1] ^= 1;
        assertNull(cipher.open(key, nonce, aad, tamperedTag));
    }

    public void testSealAndOpenLeaveCallersInputsUnmodified() throws Exception {
        DraftCipher cipher = new DraftCipher();
        byte[] key = sequence(32, 4, 1);
        byte[] nonce = sequence(12, 61, 1);
        byte[] aad = sequence(8, 13, 3);
        byte[] plaintext = sequence(16, 17, 7);
        byte[] keyWas = key.clone();
        byte[] nonceWas = nonce.clone();
        byte[] aadWas = aad.clone();
        byte[] plaintextWas = plaintext.clone();
        // The helper copies its inputs and wipes only the copies; caller
        // buffers are never modified. Wiping the MethodChannel key buffer is
        // the plugin's policy, outside this helper runtime.
        byte[] sealed = cipher.seal(key, nonce, aad, plaintext);
        assertTrue(Arrays.equals(keyWas, key));
        assertTrue(Arrays.equals(nonceWas, nonce));
        assertTrue(Arrays.equals(aadWas, aad));
        assertTrue(Arrays.equals(plaintextWas, plaintext));
        byte[] sealedWas = sealed.clone();
        byte[] opened = cipher.open(key, nonce, aad, sealed);
        assertTrue(Arrays.equals(plaintextWas, opened));
        assertTrue(Arrays.equals(keyWas, key));
        assertTrue(Arrays.equals(nonceWas, nonce));
        assertTrue(Arrays.equals(aadWas, aad));
        assertTrue(Arrays.equals(sealedWas, sealed));
    }

    public void testMalformedKeyNonceAndCiphertextFailClosed() throws Exception {
        DraftCipher cipher = new DraftCipher();
        byte[] key = new byte[32];
        byte[] nonce = new byte[12];
        byte[] aad = new byte[0];
        byte[] plaintext = new byte[1];
        byte[] sealed = new byte[16];
        fails(IllegalArgumentException.class, () -> cipher.seal(new byte[31], nonce, aad, plaintext));
        fails(IllegalArgumentException.class, () -> cipher.seal(new byte[0], nonce, aad, plaintext));
        fails(IllegalArgumentException.class, () -> cipher.seal(new byte[33], nonce, aad, plaintext));
        fails(IllegalArgumentException.class, () -> cipher.seal(key, new byte[11], aad, plaintext));
        fails(IllegalArgumentException.class, () -> cipher.seal(key, new byte[13], aad, plaintext));
        fails(IllegalArgumentException.class, () -> cipher.open(new byte[31], nonce, aad, sealed));
        fails(IllegalArgumentException.class, () -> cipher.open(key, new byte[0], aad, sealed));
        fails(IllegalArgumentException.class, () -> cipher.open(key, nonce, aad, new byte[15]));
        fails(IllegalArgumentException.class, () -> cipher.open(key, nonce, aad, new byte[0]));
    }

    private static byte[] sequence(int length, int start, int step) {
        byte[] bytes = new byte[length];
        for (int i = 0; i < length; i++) {
            bytes[i] = (byte) ((start + step * i) & 0xff);
        }
        return bytes;
    }

    private static byte[] fromHex(String hex) {
        assertEquals(0, hex.length() % 2);
        byte[] bytes = new byte[hex.length() / 2];
        for (int i = 0; i < bytes.length; i++) {
            bytes[i] = (byte) Integer.parseInt(hex.substring(2 * i, 2 * i + 2), 16);
        }
        return bytes;
    }

    private interface Operation { void run() throws Exception; }

    private static <T extends Exception> T fails(Class<T> type, Operation operation) throws Exception {
        try {
            operation.run();
        } catch (Exception caught) {
            if (!type.isInstance(caught)) throw caught;
            return type.cast(caught);
        }
        throw new AssertionError("Expected native operation to fail");
    }
}
