package org.kotoha.app;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;

/** Test APK only. Fixed user-local PLaMo tree backed by read-only file descriptors. */
@SuppressWarnings("deprecation")
public final class PlamoTestDocumentsProvider extends ContentProvider {
    static final String AUTHORITY = "org.kotoha.app.test.plamodocuments";
    static final String MODEL_PATH = "plamo-3-translate-0.8b-Q4_K_M.gguf";
    static final String MANIFEST_PATH = "model_manifest.json";
    static final String ENGLISH_TERMS_PATH = "LICENSE/en";
    static final String JAPANESE_TERMS_PATH = "LICENSE/ja";
    private static final String TREE_ID = "root";
    private static final String REGISTER = "register";
    private static final String CLEAR = "clear";
    private static final String DESCRIPTOR = "descriptor";
    private static final Uri BASE_URI = Uri.parse("content://" + AUTHORITY);
    private final Map<String, ParcelFileDescriptor> descriptors = new HashMap<>();

    static Uri treeUri() {
        return DocumentsContract.buildTreeDocumentUri(AUTHORITY, TREE_ID);
    }

    /** Sends one staged read-only fixture descriptor to the test provider process. */
    static void register(Context context, String path, File file)
            throws IOException {
        ParcelFileDescriptor descriptor =
                ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
        try {
            Bundle extras = new Bundle();
            extras.putParcelable(DESCRIPTOR, descriptor);
            Bundle reply = context.getContentResolver().call(BASE_URI, REGISTER, path, extras);
            if (reply == null || !reply.getBoolean("registered")) {
                throw new FileNotFoundException("test provider registration failed");
            }
        } finally {
            descriptor.close();
        }
    }

    static void clear(Context context) {
        try {
            context.getContentResolver().call(BASE_URI, CLEAR, null, null);
        } catch (Exception ignored) {
            // The provider process may already be gone during teardown.
        }
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public Bundle call(String method, String arg, Bundle extras) {
        Bundle reply = new Bundle();
        if (REGISTER.equals(method)) {
            ParcelFileDescriptor descriptor = extras == null
                    ? null
                    : (ParcelFileDescriptor) extras.getParcelable(DESCRIPTOR);
            if (descriptor == null || !isKnownFile(arg)) {
                reply.putBoolean("registered", false);
                return reply;
            }
            synchronized (descriptors) {
                ParcelFileDescriptor previous = descriptors.put(arg, descriptor);
                if (previous != null) {
                    try {
                        previous.close();
                    } catch (IOException ignored) {
                        // Replacing the fixture registration does not keep the old descriptor.
                    }
                }
            }
            reply.putBoolean("registered", true);
            return reply;
        }
        if (CLEAR.equals(method)) {
            synchronized (descriptors) {
                for (ParcelFileDescriptor descriptor : descriptors.values()) {
                    try {
                        descriptor.close();
                    } catch (IOException ignored) {
                        // Best-effort test teardown only.
                    }
                }
                descriptors.clear();
            }
            reply.putBoolean("cleared", true);
            return reply;
        }
        return super.call(method, arg, extras);
    }

    private static boolean isKnownFile(String path) {
        return MODEL_PATH.equals(path)
                || MANIFEST_PATH.equals(path)
                || ENGLISH_TERMS_PATH.equals(path)
                || JAPANESE_TERMS_PATH.equals(path);
    }

    @Override
    public Cursor query(
            Uri uri,
            String[] projection,
            String selection,
            String[] selectionArgs,
            String sortOrder) {
        String[] columns = projection == null
                ? new String[] {
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                }
                : projection;
        MatrixCursor cursor = new MatrixCursor(columns);
        String parent = DocumentsContract.getDocumentId(uri);
        if (TREE_ID.equals(parent)) {
            addRow(cursor, columns, TREE_ID + "/LICENSE", "LICENSE",
                    DocumentsContract.Document.MIME_TYPE_DIR);
            addRow(cursor, columns, TREE_ID + "/" + MANIFEST_PATH, MANIFEST_PATH,
                    "application/json");
            addRow(cursor, columns, TREE_ID + "/" + MODEL_PATH, MODEL_PATH,
                    "application/octet-stream");
        } else if ((TREE_ID + "/LICENSE").equals(parent)) {
            addRow(cursor, columns, TREE_ID + "/" + ENGLISH_TERMS_PATH, "en",
                    "text/plain");
            addRow(cursor, columns, TREE_ID + "/" + JAPANESE_TERMS_PATH, "ja",
                    "text/plain");
        }
        return cursor;
    }

    private static void addRow(
            MatrixCursor cursor,
            String[] projection,
            String id,
            String name,
            String mimeType) {
        Object[] values = new Object[projection.length];
        for (int index = 0; index < projection.length; index++) {
            if (DocumentsContract.Document.COLUMN_DOCUMENT_ID.equals(projection[index])) {
                values[index] = id;
            } else if (DocumentsContract.Document.COLUMN_DISPLAY_NAME.equals(projection[index])) {
                values[index] = name;
            } else if (DocumentsContract.Document.COLUMN_MIME_TYPE.equals(projection[index])) {
                values[index] = mimeType;
            }
        }
        cursor.addRow(values);
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode)
            throws FileNotFoundException {
        if (mode == null || !mode.startsWith("r")) {
            throw new FileNotFoundException("read-only test package");
        }
        String id = DocumentsContract.getDocumentId(uri);
        String prefix = TREE_ID + "/";
        if (id == null || !id.startsWith(prefix)) {
            throw new FileNotFoundException("not a package file");
        }
        String path = id.substring(prefix.length());
        synchronized (descriptors) {
            ParcelFileDescriptor stored = descriptors.get(path);
            if (stored == null) {
                throw new FileNotFoundException("unregistered test file");
            }
            try {
                Os.lseek(stored.getFileDescriptor(), 0, OsConstants.SEEK_SET);
                return ParcelFileDescriptor.dup(stored.getFileDescriptor());
            } catch (ErrnoException error) {
                throw new FileNotFoundException("seek failed");
            } catch (IOException error) {
                throw new FileNotFoundException("descriptor duplicate failed");
            }
        }
    }

    @Override
    public String getType(Uri uri) {
        String id = DocumentsContract.getDocumentId(uri);
        if (id == null) return null;
        if ((TREE_ID + "/LICENSE").equals(id)) {
            return DocumentsContract.Document.MIME_TYPE_DIR;
        }
        if (id.endsWith("/LICENSE/en") || id.endsWith("/LICENSE/ja")) {
            return "text/plain";
        }
        if (id.endsWith("/" + MANIFEST_PATH)) return "application/json";
        return "application/octet-stream";
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        return null;
    }

    @Override
    public int delete(Uri uri, String selection, String[] selectionArgs) {
        return 0;
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) {
        return 0;
    }
}
