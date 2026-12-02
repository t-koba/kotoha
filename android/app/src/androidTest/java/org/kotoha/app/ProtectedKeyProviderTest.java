package org.kotoha.app;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.test.InstrumentationTestCase;
import java.io.File;
import java.io.FileOutputStream;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import javax.crypto.AEADBadTagException;
import javax.crypto.KeyGenerator;

public final class ProtectedKeyProviderTest extends InstrumentationTestCase {
    private static final byte[] SYNTHETIC = {1, 2, 3, 4};
    private final List<String> aliases = new ArrayList<>();
    private File directory;

    private String newAlias() {
        String alias = "org.kotoha.app.protected_key.test." + UUID.randomUUID();
        aliases.add(alias);
        return alias;
    }

    private KeyStore keyStore() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        return store;
    }

    @Override public void runBare() throws Throwable {
        try {
            super.runBare();
        } catch (Exception ignored) {
            fail("Unexpected native provider test failure");
        }
    }

    @Override protected void tearDown() throws Exception {
        for (String alias : aliases) keyStore().deleteEntry(alias);
        if (directory != null) {
            for (File file : directory.listFiles()) assertTrue(file.delete());
            assertTrue(directory.delete());
        }
        super.tearDown();
    }

    public void testRoundTripReuseAndTamperRejection() throws Exception {
        String alias = newAlias();
        AndroidKeyCipher first = new AndroidKeyCipher(alias);
        byte[] input = SYNTHETIC.clone();
        byte[] original = first.protect(input);
        assertTrue(Arrays.equals(input, SYNTHETIC));
        assertEquals(30 + input.length, original.length);
        AndroidKeyCipher reopened = new AndroidKeyCipher(alias);
        byte[] next = reopened.protect(input);
        assertFalse(Arrays.equals(
            Arrays.copyOfRange(original, 2, 14), Arrays.copyOfRange(next, 2, 14)));
        byte[] frame = original.clone();
        assertTrue(Arrays.equals(reopened.unprotect(frame), SYNTHETIC));
        assertTrue(Arrays.equals(frame, original));
        assertTrue(Arrays.equals(first.unprotect(next), SYNTHETIC));

        frame[frame.length - 1] ^= 1;
        // Still a structurally valid frame; authentication must reject it.
        fails(AEADBadTagException.class, () -> reopened.unprotect(frame));
    }

    public void testMissingAliasDoesNotGenerate() throws Exception {
        byte[] frame = new AndroidKeyCipher(newAlias()).protect(SYNTHETIC);
        String missing = newAlias();
        assertFalse(keyStore().containsAlias(missing));
        fails(IllegalStateException.class, () -> new AndroidKeyCipher(missing).unprotect(frame));
        assertFalse(keyStore().containsAlias(missing));
    }

    public void testIncompatibleEntryIsNotReplaced() throws Exception {
        String alias = newAlias();
        KeyGenerator generator = KeyGenerator.getInstance("HmacSHA256", "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setDigests(KeyProperties.DIGEST_SHA256).build());
        generator.generateKey();
        fails(IllegalStateException.class, () -> new AndroidKeyCipher(alias).protect(SYNTHETIC));
        assertEquals("HmacSHA256", keyStore().getKey(alias, null).getAlgorithm());
    }

    public void testConcurrentFirstUsePreservesEveryFrame() throws Exception {
        String alias = newAlias();
        int workers = 6;
        CountDownLatch ready = new CountDownLatch(workers);
        CountDownLatch start = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(workers);
        List<Future<byte[]>> frames = new ArrayList<>();
        try {
            for (int i = 0; i < workers; ++i) {
                frames.add(pool.submit(() -> {
                    AndroidKeyCipher cipher = new AndroidKeyCipher(alias);
                    ready.countDown();
                    if (!start.await(10, TimeUnit.SECONDS)) throw new IllegalStateException();
                    return cipher.protect(SYNTHETIC);
                }));
            }
            assertTrue(ready.await(10, TimeUnit.SECONDS));
            start.countDown();
            AndroidKeyCipher reopened = new AndroidKeyCipher(alias);
            for (Future<byte[]> frame : frames) {
                assertTrue(Arrays.equals(
                    reopened.unprotect(frame.get(15, TimeUnit.SECONDS)), SYNTHETIC));
            }
        } finally {
            pool.shutdownNow();
            assertTrue(pool.awaitTermination(15, TimeUnit.SECONDS));
        }
    }

    public void testFileNoReplaceAndFailClosed() throws Exception {
        File cache = getInstrumentation().getTargetContext().getCacheDir();
        File fixture = new File(cache, "protected-key-test-" + UUID.randomUUID());
        assertTrue(fixture.mkdir());
        directory = fixture;
        AndroidProtectedKeyFile file = new AndroidProtectedKeyFile(directory);
        File committed = new File(directory, "db-key.android");
        File pending = new File(directory, "db-key.android.pending");
        assertNull(file.read());
        assertEquals(0, directory.list().length);
        AndroidProtectedKeyFile misplaced = new AndroidProtectedKeyFile(new File(directory, "absent-directory"));
        assertEquals(OsConstants.ENOENT, fails(ErrnoException.class, misplaced::read).errno);

        AndroidKeyCipher cipher = new AndroidKeyCipher(newAlias());
        byte[] original = fileFrame(cipher.protect(SYNTHETIC));
        byte[] next = fileFrame(cipher.protect(SYNTHETIC));
        assertTrue(pending.createNewFile());
        fails("creation_pending", file::read);
        fails("creation_pending", () -> file.create(original));
        assertTrue(pending.isFile());
        assertTrue(pending.delete()); // test fixture only

        file.create(original);
        assertFalse(pending.exists());
        assertTrue(Arrays.equals(original, file.read()));
        fails("already_exists", () -> file.create(next));
        assertTrue(Arrays.equals(original, file.read()));
        assertTrue(pending.createNewFile());
        fails("creation_pending", file::read);
        assertTrue(pending.delete());
        try (FileOutputStream out = new FileOutputStream(committed)) {
            out.write(original, 0, original.length - 1);
        }
        fails("format", file::read);
        fails("already_exists", () -> file.create(next));
        assertTrue(committed.delete());

        Os.symlink(pending.getPath(), committed.getPath());
        assertEquals(OsConstants.ELOOP, fails(ErrnoException.class, file::read).errno);
    }

    private static byte[] fileFrame(byte[] frame) {
        byte[] bytes = new byte[5 + frame.length];
        byte[] header = {0x4b, 0x4b, 0x45, 0x59, 1};
        System.arraycopy(header, 0, bytes, 0, header.length);
        System.arraycopy(frame, 0, bytes, header.length, frame.length);
        return bytes;
    }

    private interface Operation { void run() throws Exception; }

    private static void fails(String code, Operation operation) throws Exception {
        assertEquals(code, fails(KeyFileFailure.class, operation).getCode());
    }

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
