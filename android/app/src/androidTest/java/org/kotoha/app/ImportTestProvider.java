package org.kotoha.app;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/** Test APK only. Synthetic provider bytes live in a pipe, never a staged file. */
public final class ImportTestProvider extends ContentProvider {
    static final byte[] BYTES = new byte[] {65, 10, (byte) 0xe6, (byte) 0x97, (byte) 0xa5};
    // A complete multilingual UTF-8 fixture chunk divides all configured profile sizes.
    static final byte[] PROFILE_CHUNK = (new String(new char[1003]).replace('\0', 'a')
            + "日本語 مرحبا\n").getBytes(java.nio.charset.StandardCharsets.UTF_8);
    final AtomicInteger cursorsClosed = new AtomicInteger();
    final AtomicInteger streamsOpened = new AtomicInteger();
    final AtomicInteger streamsClosed = new AtomicInteger();
    static final java.util.concurrent.atomic.AtomicReference<byte[]> BACKUP_CAPTURED =
            new AtomicReference<>();

    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri uri) { return "text/plain"; }
    @Override public Cursor query(Uri uri, String[] projection, String selection,
            String[] args, String sortOrder) {
        MatrixCursor cursor = new MatrixCursor(new String[] {OpenableColumns.DISPLAY_NAME}) {
            @Override public void close() { super.close(); cursorsClosed.incrementAndGet(); }
        };
        String kind = uri.getLastPathSegment();
        cursor.addRow(new Object[] {"missing".equals(kind) ? null
                // A display name no supported document type claims; keep it that way.
                : "unsupported".equals(kind) ? "sample.xyz"
                : "subtitle".equals(kind) ? "sample.SubRip.srt"
                : "docx".equals(kind) ? "sample.docx"
                : "backup".equals(kind) ? "workspace.kotoha-backup" : "sample.MaRkDoWn"});
        return cursor;
    }
    // Backup export writes the sealed envelope through a writable
    // descriptor. The provider hands the resolver a dup of a pipe write
    // end (its own copy closed first) and drains the read end into memory;
    // EOF - the resolver closing its end after the write - publishes the
    // complete bytes in BACKUP_CAPTURED. The provider runs in the test
    // APK's process while the test runs in the target process, so the
    // static never crosses: the test clears and reads the capture through
    // the resolver (call / the backup-captured URI), and restore reads
    // BACKUP_CAPTURED provider-side when serving /backup.
    // Counters stay untouched: closure assertions cover the read path only.
    private static final Uri BACKUP_URI =
            Uri.parse("content://org.kotoha.app.test.documents/backup");
    private static final Uri CAPTURED_URI =
            Uri.parse("content://org.kotoha.app.test.documents/backup-captured");

    static void clearCapturedBackup(android.content.Context context) {
        try {
            context.getContentResolver().call(BACKUP_URI, "clearBackupCapture", null, null);
        } catch (Exception error) {
            throw new AssertionError(error);
        }
        BACKUP_CAPTURED.set(null);
    }

    static byte[] readCapturedBackup(android.content.Context context) {
        try (InputStream in = context.getContentResolver().openInputStream(CAPTURED_URI)) {
            ByteArrayOutputStream captured = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            int count;
            while ((count = in.read(buffer)) >= 0) {
                if (count > 0) captured.write(buffer, 0, count);
            }
            return captured.toByteArray();
        } catch (Exception ignored) {
            return null;
        }
    }

    // compileSdk 36 removed the Uri-form call override; the resolver's
    // call(Uri, ...) dispatches to this method-name form.
    @Override public Bundle call(String method, String arg, Bundle extras) {
        if ("clearBackupCapture".equals(method)) {
            BACKUP_CAPTURED.set(null);
            return new Bundle();
        }
        return super.call(method, arg, extras);
    }

    private ParcelFileDescriptor openBackupCapture() throws FileNotFoundException {
        try {
            ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
            ParcelFileDescriptor writeSide = pipe[1].dup();
            pipe[1].close();
            ByteArrayOutputStream captured = new ByteArrayOutputStream();
            new Thread(() -> {
                try (ParcelFileDescriptor.AutoCloseInputStream in =
                        new ParcelFileDescriptor.AutoCloseInputStream(pipe[0])) {
                    byte[] buffer = new byte[8192];
                    int count;
                    while ((count = in.read(buffer)) >= 0) {
                        if (count > 0) captured.write(buffer, 0, count);
                    }
                } catch (IOException ignored) {
                } finally {
                    BACKUP_CAPTURED.set(captured.toByteArray());
                }
            }).start();
            return writeSide;
        } catch (IOException error) {
            throw new FileNotFoundException("fixture");
        }
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode)
            throws FileNotFoundException {
        if (mode == null || !mode.startsWith("w")) return super.openFile(uri, mode);
        return openBackupCapture();
    }
    @Override public AssetFileDescriptor openAssetFile(Uri uri, String mode)
            throws FileNotFoundException {
        if ("open-error".equals(uri.getLastPathSegment())) throw new FileNotFoundException("fixture");
        if (mode != null && mode.startsWith("w")) {
            return new AssetFileDescriptor(openBackupCapture(), 0,
                    AssetFileDescriptor.UNKNOWN_LENGTH);
        }
        if ("backup-captured".equals(uri.getLastPathSegment())) {
            byte[] snapshot = BACKUP_CAPTURED.get();
            if (snapshot == null) throw new FileNotFoundException("fixture");
            try {
                ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
                new Thread(() -> {
                    try (ParcelFileDescriptor.AutoCloseOutputStream out =
                            new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) {
                        out.write(snapshot);
                    } catch (IOException ignored) { /* Reader may detach. */ }
                }).start();
                return new AssetFileDescriptor(pipe[0], 0,
                        AssetFileDescriptor.UNKNOWN_LENGTH);
            } catch (IOException error) { throw new FileNotFoundException("fixture"); }
        }
        try {
            ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
            streamsOpened.incrementAndGet();
            new Thread(() -> {
                try (ParcelFileDescriptor.AutoCloseOutputStream out =
                        new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) {
                    byte[] backup = "backup".equals(uri.getLastPathSegment())
                            ? BACKUP_CAPTURED.get() : null;
                    if (backup != null) {
                        out.write(backup);
                    } else {
                        String requested = uri.getQueryParameter("profileBytes");
                        if (requested == null) {
                            out.write(BYTES);
                        } else {
                            int requestedBytes = Integer.parseInt(requested);
                            if (requestedBytes % PROFILE_CHUNK.length != 0) {
                                throw new IOException(
                                        "profileBytes must be divisible by the UTF-8 fixture chunk");
                            }
                            for (int n = 0; n < requestedBytes; n += PROFILE_CHUNK.length) {
                                out.write(PROFILE_CHUNK);
                            }
                        }
                    }
                } catch (IOException ignored) { /* Reader may reject or detach. */ }
            }).start();
            return new AssetFileDescriptor(pipe[0], 0, AssetFileDescriptor.UNKNOWN_LENGTH) {
                @Override public FileInputStream createInputStream() {
                    return new ParcelFileDescriptor.AutoCloseInputStream(pipe[0]) {
                        @Override public int read(byte[] bytes) throws IOException {
                            return read(bytes, 0, bytes.length);
                        }
                        @Override public int read(byte[] bytes, int offset, int length) throws IOException {
                            if ("stream-error".equals(uri.getLastPathSegment())) throw new IOException("fixture");
                            return super.read(bytes, offset, length);
                        }
                        @Override public void close() throws IOException {
                            try { super.close(); } finally { streamsClosed.incrementAndGet(); }
                        }
                    };
                }
            };
        } catch (IOException error) { throw new FileNotFoundException("fixture"); }
    }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { throw new UnsupportedOperationException(); }
}
