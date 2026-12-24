package org.kotoha.app;

import android.app.Activity;
import android.content.ContentProvider;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Intent;
import android.database.sqlite.SQLiteDatabase;
import android.content.pm.ProviderInfo;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.provider.DocumentsContract;
import org.json.JSONArray;
import org.json.JSONObject;
import android.test.ActivityInstrumentationTestCase2;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMethodCodec;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicReference;
import kotlin.Unit;
import kotlin.jvm.functions.Function0;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Synthetic SAF selection, integrity, lifecycle, and app-private storage checks.
 * These fixtures do not exercise live DocumentsUI or use real model packages.
 */
@SuppressWarnings("deprecation")
public final class ModelPackageTest extends ActivityInstrumentationTestCase2<MainActivity> {
    private static final String AUTHORITY = "org.kotoha.app.test.modeldocuments";

    public ModelPackageTest() {
        super(MainActivity.class);
    }

    static final class StoreOperation implements ModelPackageStore.Operation {
        private InputStream stream;
        private volatile boolean cancelled;

        @Override
        public void checkActive() {
            if (cancelled) throw new IllegalStateException("cancelled");
        }

        @Override
        public void commit(Function0<Unit> move) {
            checkActive();
            move.invoke();
        }

        @Override
        public boolean isCancelled() {
            return cancelled;
        }

        @Override
        public InputStream getStream() {
            return stream;
        }

        @Override
        public void setStream(InputStream stream) {
            this.stream = stream;
        }
    }

    private static final class Reply implements MethodChannel.Result {
        final CountDownLatch done = new CountDownLatch(1);
        final AtomicInteger completions = new AtomicInteger();
        Object value;
        String error;

        @Override
        public void success(Object value) {
            this.value = value;
            complete();
        }

        @Override
        public void error(String code, String message, Object details) {
            error = code;
            complete();
        }

        @Override
        public void notImplemented() {
            error = "notImplemented";
            complete();
        }

        private void complete() {
            completions.incrementAndGet();
            done.countDown();
        }
    }

    private static final class CapturingActivity extends Activity {
        Intent intent;
        int requestCode = -1;
        int revocationCalls;
        ContentResolver testResolver;
        File testNoBackup;

        @Override
        public File getNoBackupFilesDir() {
            return testNoBackup != null ? testNoBackup : super.getNoBackupFilesDir();
        }

        @Override
        public ContentResolver getContentResolver() {
            if (testResolver != null) {
                return testResolver;
            }
            return super.getContentResolver();
        }

        @Override
        public void revokeUriPermission(Uri uri, int modeFlags) {
            revocationCalls++;
        }

        @Override
        public void startActivityForResult(Intent intent, int requestCode) {
            this.intent = intent;
            this.requestCode = requestCode;
        }
    }

    /**
     * Shared fake DocumentsProvider plumbing for model-package tests.
     *
     * <p>Configurable fixed rows (parent/name/mime as used today) plus
     * contents-derived children, optional first-query blocking with the exact
     * BlockingPackageProvider latch interplay, and integrity byte serving with
     * optional open blocking. Subclasses only configure rows/flags or reject
     * opens; row storage, helpers and stubs live here.
     */
    private static class FakePackageProvider extends ContentProvider {
        final Map<String, byte[]> contents = new HashMap<>();
        final Map<String, File> fileContents = new HashMap<>();
        final AtomicInteger opens = new AtomicInteger();
        final AtomicReference<ParcelFileDescriptor> lastDescriptor =
                new AtomicReference<>();
        volatile String blockPath;
        volatile CountDownLatch openEntered;
        volatile CountDownLatch releaseOpen;

        final CountDownLatch entered = new CountDownLatch(1);
        final CountDownLatch releaseQuery = new CountDownLatch(1);
        final CountDownLatch queryReturned = new CountDownLatch(1);
        volatile MatrixCursor returnedCursor;
        final AtomicInteger queries = new AtomicInteger();
        volatile boolean blockFirstQuery;
        final Map<String, Map<String, String>> fixedRows = new HashMap<>();

        void addFixedRow(String parent, String name, String mimeType) {
            Map<String, String> children = fixedRows.get(parent);
            if (children == null) {
                children = new HashMap<>();
                fixedRows.put(parent, children);
            }
            children.put(name, mimeType);
        }

        @Override
        public boolean onCreate() {
            return true;
        }

        @Override
        public Cursor query(
                Uri uri,
                String[] projection,
                String selection,
                String[] selectionArgs,
                String sortOrder) {
            int n = queries.incrementAndGet();
            if (blockFirstQuery && n == 1) {
                entered.countDown();
                try {
                    // Bounded block: the test releases this after cancelling.
                    releaseQuery.await(10, TimeUnit.SECONDS);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                }
                String parent;
                try {
                    parent = DocumentsContract.getDocumentId(uri);
                } catch (Exception e) {
                    parent = "";
                }
                String[] cols = projection != null ? projection : new String[0];
                MatrixCursor cursor = new MatrixCursor(cols);
                fillRows(cursor, projection, parent);
                returnedCursor = cursor;
                queryReturned.countDown();
                return cursor;
            }
            if (blockFirstQuery) {
                String[] cols = projection != null ? projection : new String[0];
                return new MatrixCursor(cols);
            }
            String parent = DocumentsContract.getDocumentId(uri);
            MatrixCursor cursor = new MatrixCursor(projection);
            fillRows(cursor, projection, parent);
            return cursor;
        }

        private void fillRows(MatrixCursor cursor, String[] projection, String parent) {
            Map<String, String> fixed = fixedRows.get(parent);
            if (fixed != null) {
                for (Map.Entry<String, String> child : fixed.entrySet()) {
                    addRow(cursor, projection, parent + "/" + child.getKey(),
                            child.getKey(), child.getValue());
                }
                return;
            }
            String prefix;
            if ("root".equals(parent)) {
                prefix = "";
            } else if (parent.startsWith("root/")) {
                prefix = parent.substring("root/".length()) + "/";
            } else {
                return;
            }
            Map<String, String> children = new HashMap<>();
            Set<String> paths = new HashSet<>(contents.keySet());
            paths.addAll(fileContents.keySet());
            for (String path : paths) {
                if (!path.startsWith(prefix)) continue;
                String remainder = path.substring(prefix.length());
                int slash = remainder.indexOf('/');
                String name = slash < 0 ? remainder : remainder.substring(0, slash);
                if (!name.isEmpty()) {
                    children.put(name, slash < 0
                            ? "application/octet-stream"
                            : DocumentsContract.Document.MIME_TYPE_DIR);
                }
            }
            for (Map.Entry<String, String> child : children.entrySet()) {
                addRow(cursor, projection, parent + "/" + child.getKey(), child.getKey(),
                        child.getValue());
            }
        }

        private static void addRow(
                MatrixCursor cursor,
                String[] projection,
                String id,
                String name,
                String mimeType) {
            if (projection == null) {
                return;
            }
            Object[] values = new Object[projection.length];
            for (int i = 0; i < projection.length; i++) {
                if (DocumentsContract.Document.COLUMN_DOCUMENT_ID.equals(projection[i])) {
                    values[i] = id;
                } else if (DocumentsContract.Document.COLUMN_DISPLAY_NAME.equals(projection[i])) {
                    values[i] = name;
                } else if (DocumentsContract.Document.COLUMN_MIME_TYPE.equals(projection[i])) {
                    values[i] = mimeType;
                }
            }
            cursor.addRow(values);
        }

        @Override
        public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
            opens.incrementAndGet();
            String id = DocumentsContract.getDocumentId(uri);
            String name = id.startsWith("root/") ? id.substring("root/".length()) : "";
            CountDownLatch entered = openEntered;
            if (entered != null && (blockPath == null || blockPath.equals(name))) {
                entered.countDown();
                CountDownLatch release = releaseOpen;
                if (release != null) {
                    try {
                        // Bounded block so a cancellation test cannot hang the runner.
                        release.await(10, TimeUnit.SECONDS);
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                    }
                }
            }
            File backed = fileContents.get(name);
            if (backed != null) {
                try {
                    return ParcelFileDescriptor.open(
                            backed, ParcelFileDescriptor.MODE_READ_ONLY);
                } catch (Exception e) {
                    throw new FileNotFoundException("staged fixture: " + e);
                }
            }
            byte[] data = contents.get(name);
            if (data == null) throw new FileNotFoundException("synthetic file missing");
            try {
                File file = File.createTempFile("kotoha-integrity", ".bin",
                        getContext().getCacheDir());
                try {
                    try (FileOutputStream out = new FileOutputStream(file)) {
                        out.write(data);
                    }
                    ParcelFileDescriptor descriptor =
                            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
                    lastDescriptor.set(descriptor);
                    return descriptor;
                } finally {
                    file.delete(); // The open descriptor owns the anonymous file now.
                }
            } catch (Exception e) {
                throw new FileNotFoundException("synthetic fixture: " + e);
            }
        }

        @Override
        public String getType(Uri uri) {
            return null;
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

    /** Minimal synthetic DocumentsProvider response for nested path traversal. */
    private static final class PackageProvider extends FakePackageProvider {
        PackageProvider() {
            addFixedRow("root", "license", DocumentsContract.Document.MIME_TYPE_DIR);
            addFixedRow("root", "weights.bin", "application/octet-stream");
            addFixedRow("root/license", "terms.txt", "text/plain");
        }
    }

    /** Synthetic provider whose first query blocks until released; never serves weights. */
    private static final class BlockingPackageProvider extends FakePackageProvider {
        BlockingPackageProvider() {
            blockFirstQuery = true;
            addFixedRow("root", "license", DocumentsContract.Document.MIME_TYPE_DIR);
        }

        @Override
        public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
            opens.incrementAndGet();
            throw new FileNotFoundException("synthetic: no weights");
        }

        @Override
        public AssetFileDescriptor openAssetFile(Uri uri, String mode) throws FileNotFoundException {
            opens.incrementAndGet();
            throw new FileNotFoundException("synthetic: no weights");
        }
    }

    private static ActivityPluginBinding binding(Activity activity) {
        return (ActivityPluginBinding) Proxy.newProxyInstance(
                ActivityPluginBinding.class.getClassLoader(),
                new Class<?>[] {ActivityPluginBinding.class},
                (proxy, method, args) -> "getActivity".equals(method.getName()) ? activity : null);
    }

    private void await(Reply reply) throws Exception {
        Bundle args = ((android.test.InstrumentationTestRunner) getInstrumentation()).getArguments();
        long timeout = Long.parseLong(args.getString("axTimeoutMillis", "10000"));
        assertTrue("Native model-package step completed",
                reply.done.await(timeout, TimeUnit.MILLISECONDS));
        assertEquals(1, reply.completions.get());
    }

    private void call(
            ModelPackagePlugin plugin,
            String method,
            Map<String, Object> args,
            Reply reply) throws Throwable {
        runTestOnUiThread(() -> {
            java.nio.ByteBuffer encoded = StandardMethodCodec.INSTANCE.encodeMethodCall(
                    new MethodCall(method, args));
            encoded.flip();
            plugin.onMethodCall(StandardMethodCodec.INSTANCE.decodeMethodCall(encoded), reply);
        });
    }

    public void testSafePathRejectsUnsafePathsAndCharacters() {
        assertTrue(ModelPackageStore.isSafePath("model_manifest.json"));
        assertTrue(ModelPackageStore.isSafePath("license/terms.txt"));
        for (String bad : new String[] {
                "", "/abs.txt", "../terms.txt", "a/../b", "a/./b", "a//b",
                "a\\b", "C:terms.txt", "a:b", ".", "..", "a/.", "a/..",
                "NUL.txt", "dir/name. ", "bad" + (char) 1 + "name", "a?.txt"}) {
            assertFalse("Rejected: " + bad, ModelPackageStore.isSafePath(bad));
        }
        assertFalse(
                "Rejected DEL control character",
                ModelPackageStore.isSafePath("bad" + (char) 0x7f + "name"));
        // 255 U+00E9 chars fit the character count but exceed 255 UTF-8 bytes.
        String nonAsciiComponent = repeat("\u00E9", 255);
        assertEquals(255, nonAsciiComponent.length());
        assertFalse(
                "Rejected non-ASCII component before byte-length checks",
                ModelPackageStore.isSafePath(nonAsciiComponent));
        assertFalse(
                "Rejected embedded non-ASCII path",
                ModelPackageStore.isSafePath("license/t\u00E9rms.txt"));
    }

    private static String repeat(String unit, int count) {
        StringBuilder out = new StringBuilder(unit.length() * count);
        for (int i = 0; i < count; i++) {
            out.append(unit);
        }
        return out.toString();
    }

    private static String joinSlash(String unit, int count) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < count; i++) {
            if (i > 0) {
                out.append('/');
            }
            out.append(unit);
        }
        return out.toString();
    }

    public void testSafePathEnforcesLengthAndDepthBounds() {
        String maxTotal = joinSlash(repeat("a", 204), 5);
        assertEquals(1024, maxTotal.length());
        String overTotal = maxTotal + "b";
        assertEquals(1025, overTotal.length());
        String maxComponent = repeat("a", 255);
        String overComponent = repeat("a", 256);
        String maxDepth = joinSlash("a", 32);
        assertEquals(32, maxDepth.split("/").length);
        String overDepth = joinSlash("a", 33);
        assertEquals(33, overDepth.split("/").length);
        assertTrue(ModelPackageStore.isSafePath(maxTotal));
        assertTrue(ModelPackageStore.isSafePath(maxComponent));
        assertTrue(ModelPackageStore.isSafePath(maxDepth));
        assertFalse("Rejected over-long path", ModelPackageStore.isSafePath(overTotal));
        assertFalse("Rejected over-long component", ModelPackageStore.isSafePath(overComponent));
        assertFalse("Rejected over-deep path", ModelPackageStore.isSafePath(overDepth));
    }

    public void testResolveRejectsUnsafePathBeforeQuery() {
        try {
            ModelPackageStore.resolveDocument(
                    getInstrumentation().getTargetContext().getContentResolver(),
                    Uri.parse("content://org.kotoha.app.test.documents/tree/root"),
                    "../terms.txt");
            fail("unsafe path");
        } catch (IllegalArgumentException expected) {
            // Expected: no provider query is needed for an invalid path.
        }
    }

    public void testResolveWalksNestedDirectoryAndReturnsTermsFile() {
        PackageProvider provider = new PackageProvider();
        ProviderInfo info = new ProviderInfo();
        info.authority = AUTHORITY;
        provider.attachInfo(getInstrumentation().getTargetContext(), info);
        ContentResolver resolver = ContentResolver.wrap(provider);
        Uri tree = DocumentsContract.buildTreeDocumentUri(AUTHORITY, "root");

        Uri file = ModelPackageStore.resolveDocument(resolver, tree, "license/terms.txt");

        assertEquals("root/license/terms.txt", DocumentsContract.getDocumentId(file));
    }

    public void testResolveFailsClosedOnUnresolvableTree() {
        try {
            ModelPackageStore.resolveDocument(
                    getInstrumentation().getTargetContext().getContentResolver(),
                    Uri.parse("content://org.kotoha.app.test.documents/tree/missing"),
                    "license/terms.txt");
            fail("missing tree");
        } catch (Exception expected) {
            // Provider failure and incomplete metadata must fail closed.
        }
    }

    public void testSelectDirectoryRequestsTemporaryReadOnlyGrant() throws Throwable {
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        CapturingActivity activity = new CapturingActivity();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        Reply reply = new Reply();
        call(plugin, "selectDirectory", null, reply);

        assertNotNull(activity.intent);
        assertEquals(Intent.ACTION_OPEN_DOCUMENT_TREE, activity.intent.getAction());
        assertTrue((activity.intent.getFlags() & Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0);
        assertEquals(0, activity.intent.getFlags() & Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        assertEquals(0, activity.intent.getFlags() & Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
        assertTrue(activity.requestCode >= 0);

        int code = activity.requestCode;
        runTestOnUiThread(() -> plugin.onActivityResult(code, Activity.RESULT_CANCELED, null));
        await(reply);
        assertEquals(Boolean.FALSE, reply.value);
        runTestOnUiThread(plugin::onDetachedFromActivity);
    }

    public void testSelectionAcceptsReadOnlyTreeAndRejectsWriteGrant() throws Throwable {
        for (boolean grantWrite : new boolean[] {false, true}) {
            ModelPackagePlugin plugin = new ModelPackagePlugin();
            CapturingActivity activity = new CapturingActivity();
            runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
            Reply reply = new Reply();
            call(plugin, "selectDirectory", null, reply);

            Intent data = new Intent().setData(DocumentsContract.buildTreeDocumentUri(AUTHORITY, "root"));
            data.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            if (grantWrite) data.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
            int code = activity.requestCode;
            runTestOnUiThread(() -> plugin.onActivityResult(code, Activity.RESULT_OK, data));
            await(reply);
            assertEquals(Boolean.valueOf(!grantWrite), reply.value);
            assertEquals("never revoke cross-package SAF grants", 0, activity.revocationCalls);
            if (!grantWrite) {
                Reply release = new Reply();
                call(plugin, "release", null, release);
                await(release);
                Reply afterRelease = new Reply();
                Map<String, Object> readArgs = new HashMap<>();
                readArgs.put("path", "license/terms.txt");
                readArgs.put("maxBytes", 1024 * 1024);
                call(plugin, "readFile", readArgs, afterRelease);
                await(afterRelease);
                assertEquals("invalid", afterRelease.error);
            }
            runTestOnUiThread(plugin::onDetachedFromActivity);
            assertEquals(0, activity.revocationCalls);
        }
    }

    public void testReleaseAbandonsPendingSelectionAndIgnoresLateTree() throws Throwable {
        // Synthetic callback only; this does not exercise live DocumentsUI/provider behavior.
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        CapturingActivity activity = new CapturingActivity();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        Reply selection = new Reply();
        call(plugin, "selectDirectory", null, selection);
        int code = activity.requestCode;

        Reply release = new Reply();
        call(plugin, "release", null, release);
        await(release);
        assertNull(release.error);
        await(selection);
        assertEquals("released", selection.error);

        Intent lateTree = new Intent()
                .setData(DocumentsContract.buildTreeDocumentUri(AUTHORITY, "root"))
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        AtomicReference<Boolean> consumed = new AtomicReference<>();
        runTestOnUiThread(() ->
                consumed.set(plugin.onActivityResult(code, Activity.RESULT_OK, lateTree)));
        assertEquals("Late picker result consumed as abandoned", Boolean.TRUE, consumed.get());
        assertEquals(1, selection.completions.get());

        Reply read = new Reply();
        Map<String, Object> args = new HashMap<>();
        args.put("path", "license/terms.txt");
        args.put("maxBytes", 1024 * 1024);
        call(plugin, "readFile", args, read);
        await(read);
        assertEquals("invalid", read.error);
        runTestOnUiThread(plugin::onDetachedFromActivity);
    }

    public void testReselectionAndDetachDropTreeReferenceWithoutGlobalRevoke() throws Throwable {
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        CapturingActivity activity = new CapturingActivity();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        Uri first = DocumentsContract.buildTreeDocumentUri(AUTHORITY, "first");
        Reply initial = new Reply();
        call(plugin, "selectDirectory", null, initial);
        final int initialCode = activity.requestCode;
        runTestOnUiThread(() -> plugin.onActivityResult(initialCode, Activity.RESULT_OK,
                new Intent().setData(first).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)));
        await(initial);

        Reply next = new Reply();
        call(plugin, "selectDirectory", null, next);
        assertEquals(0, activity.revocationCalls);
        Reply duringReselection = new Reply();
        Map<String, Object> readArgs = new HashMap<>();
        readArgs.put("path", "license/terms.txt");
        readArgs.put("maxBytes", 1024 * 1024);
        call(plugin, "readFile", readArgs, duringReselection);
        await(duringReselection);
        assertEquals("invalid", duringReselection.error);
        Uri second = DocumentsContract.buildTreeDocumentUri(AUTHORITY, "second");
        final int secondCode = activity.requestCode;
        runTestOnUiThread(() -> plugin.onActivityResult(secondCode, Activity.RESULT_OK,
                new Intent().setData(second).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)));
        await(next);
        runTestOnUiThread(plugin::onDetachedFromActivity);
        Reply afterDetach = new Reply();
        call(plugin, "readFile", readArgs, afterDetach);
        await(afterDetach);
        assertEquals("invalid", afterDetach.error);
        assertEquals("do not revoke matching grants owned by other packages",
                0, activity.revocationCalls);
    }

    public void testRejectedContentResultIsNotRetainedOrGloballyRevoked() throws Throwable {
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        CapturingActivity activity = new CapturingActivity();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        Reply reply = new Reply();
        call(plugin, "selectDirectory", null, reply);
        Uri invalid = Uri.parse("content://" + AUTHORITY + "/not-a-tree");
        int code = activity.requestCode;
        Intent rejected = new Intent().setData(invalid).addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
        runTestOnUiThread(() -> plugin.onActivityResult(code, Activity.RESULT_OK, rejected));
        await(reply);
        assertEquals(Boolean.FALSE, reply.value);
        assertEquals("rejected URI is not retained or globally revoked",
                0, activity.revocationCalls);
        runTestOnUiThread(plugin::onDetachedFromActivity);
    }

    public void testReadWithoutSelectionFailsClosed() throws Throwable {
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        CapturingActivity activity = new CapturingActivity();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        Reply reply = new Reply();
        Map<String, Object> args = new HashMap<>();
        args.put("path", "license/terms.txt");
        args.put("maxBytes", 1024 * 1024);
        call(plugin, "readFile", args, reply);
        await(reply);
        assertEquals("invalid", reply.error);
        runTestOnUiThread(plugin::onDetachedFromActivity);
    }

    public void testCancelledBlockedQueryRepliesImmediatelyAndFreesSlotOnce() throws Throwable {
        // Synthetic cancellation check: the first provider query blocks on a latch,
        // release cancels the read, and no later query or stream open may follow.
        // It does not exercise live DocumentsUI/provider behavior or read model weights.
        BlockingPackageProvider provider = new BlockingPackageProvider();
        ProviderInfo info = new ProviderInfo();
        info.authority = AUTHORITY;
        provider.attachInfo(getInstrumentation().getTargetContext(), info);
        ContentResolver resolver = ContentResolver.wrap(provider);

        ModelPackagePlugin plugin = new ModelPackagePlugin();
        CapturingActivity activity = new CapturingActivity();
        activity.testResolver = resolver;
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));

        Reply select = new Reply();
        call(plugin, "selectDirectory", null, select);
        Uri tree = DocumentsContract.buildTreeDocumentUri(AUTHORITY, "root");
        Intent data =
                new Intent().setData(tree).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        final int selectCode = activity.requestCode;
        runTestOnUiThread(() -> plugin.onActivityResult(selectCode, Activity.RESULT_OK, data));
        await(select);
        assertEquals(Boolean.TRUE, select.value);

        Reply read = new Reply();
        Map<String, Object> args = new HashMap<>();
        args.put("path", "license/terms.txt");
        args.put("maxBytes", 1024 * 1024);
        call(plugin, "readFile", args, read);
        assertTrue("first provider query started",
                provider.entered.await(10, TimeUnit.SECONDS));

        Reply release = new Reply();
        call(plugin, "release", null, release);
        await(release);
        assertNull(release.error);
        Bundle runnerArgs = ((android.test.InstrumentationTestRunner) getInstrumentation())
                .getArguments();
        long promptLimitMillis = Math.min(1000L,
                Long.parseLong(runnerArgs.getString("axTimeoutMillis", "10000")));
        try {
            // Reply quickly while the provider is still held by the test latch.
            assertTrue("cancel reply is prompt while provider query is blocked",
                    read.done.await(promptLimitMillis, TimeUnit.MILLISECONDS));
            assertEquals("released", read.error);
            assertEquals(1, read.completions.get());
            assertEquals(1L, provider.queryReturned.getCount());

            // Slot remains busy until the blocked query returns.
            Reply busyProbe = new Reply();
            call(plugin, "selectDirectory", null, busyProbe);
            await(busyProbe);
            assertEquals("busy", busyProbe.error);
            assertEquals(0, provider.opens.get());
        } finally {
            provider.releaseQuery.countDown();
        }
        assertTrue("blocked provider query returned",
                provider.queryReturned.await(10, TimeUnit.SECONDS));

        // Observe slot release through the next public operation, not private state.
        long deadline = SystemClock.uptimeMillis() + 10000;
        Reply after;
        while (true) {
            if (SystemClock.uptimeMillis() > deadline) {
                fail("cancelled read slot was not freed");
            }
            after = new Reply();
            call(plugin, "selectDirectory", null, after);
            if (!after.done.await(100, TimeUnit.MILLISECONDS)) {
                break;
            }
            assertEquals("busy", after.error);
        }

        // No later query or stream open after cancellation, and one reply only.
        assertEquals(1, provider.queries.get());
        assertEquals(0, provider.opens.get());
        assertEquals(1, read.completions.get());
        assertNotNull(provider.returnedCursor);
        assertTrue("cursor is closed after cancelled resolution",
                provider.returnedCursor.isClosed());

        // Slot is freed: the next selection is accepted instead of reporting busy.
        assertNull(after.error);
        final int afterCode = activity.requestCode;
        runTestOnUiThread(() -> plugin.onActivityResult(afterCode, Activity.RESULT_CANCELED, null));
        await(after);
        assertEquals(Boolean.FALSE, after.value);
        runTestOnUiThread(plugin::onDetachedFromActivity);
    }


    /** Synthetic provider that serves fixed bytes for explicit integrity checks. */
    private static final class IntegrityPackageProvider extends FakePackageProvider {
        // Contents-driven; inherits query and byte-serving openFile unchanged.
    }

    private static byte[] knownBytes(int length) {
        byte[] data = new byte[length];
        for (int i = 0; i < length; i++) {
            data[i] = (byte) ((i * 31 + 7) & 0xff);
        }
        return data;
    }

    private static String hex(byte[] hash) {
        StringBuilder out = new StringBuilder();
        for (byte value : hash) {
            out.append(String.format("%02x", value & 0xff));
        }
        return out.toString();
    }

    static String digest(byte[] data) throws Exception {
        return hex(MessageDigest.getInstance("SHA-256").digest(data));
    }

    static String digest(File file) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        try (InputStream input = new FileInputStream(file)) {
            byte[] buffer = new byte[1024 * 1024];
            int read;
            while ((read = input.read(buffer)) >= 0) {
                if (read > 0) digest.update(buffer, 0, read);
            }
        }
        return hex(digest.digest());
    }

    private static Map<String, Object> declaration(String path, long size, String sha256) {
        Map<String, Object> entry = new HashMap<>();
        entry.put("path", path);
        entry.put("sizeBytes", size);
        entry.put("sha256", sha256);
        return entry;
    }

    private static Map<String, Object> declaration(String path, byte[] data) throws Exception {
        return declaration(path, data.length, digest(data));
    }

    private static Map<String, Object> verifyArgs(List<Map<String, Object>> files) {
        return verifyArgs(files, 64, 2L * 1024 * 1024 * 1024,
                4L * 1024 * 1024 * 1024);
    }

    private static Map<String, Object> verifyArgs(
            List<Map<String, Object>> files, long maxFiles,
            long maxFileBytes, long maxTotalBytes) {
        Map<String, Object> args = new HashMap<>();
        args.put("files", files);
        args.put("maxFiles", maxFiles);
        args.put("maxFileBytes", maxFileBytes);
        args.put("maxTotalBytes", maxTotalBytes);
        return args;
    }

    private IntegrityPackageProvider installIntegrityProvider() {
        IntegrityPackageProvider provider = new IntegrityPackageProvider();
        ProviderInfo info = new ProviderInfo();
        info.authority = AUTHORITY;
        provider.attachInfo(getInstrumentation().getTargetContext(), info);
        return provider;
    }

    private ModelPackagePlugin selectedPlugin(
            CapturingActivity activity,
            ContentResolver resolver) throws Throwable {
        activity.testResolver = resolver;
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        Reply select = new Reply();
        call(plugin, "selectDirectory", null, select);
        Uri tree = DocumentsContract.buildTreeDocumentUri(AUTHORITY, "root");
        Intent data = new Intent().setData(tree)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        final int code = activity.requestCode;
        runTestOnUiThread(() -> plugin.onActivityResult(code, Activity.RESULT_OK, data));
        await(select);
        assertEquals(Boolean.TRUE, select.value);
        return plugin;
    }

    /** Success requires exact declared length and digest on every declared file. */
    public void testVerifyFilesSucceedsOnlyForExactSizeAndDigest() throws Throwable {
        IntegrityPackageProvider provider = installIntegrityProvider();
        byte[] weights = knownBytes(9000); // crosses the fixed streaming buffer
        byte[] config = knownBytes(5);
        provider.contents.put("weights/model.gguf", weights);
        provider.contents.put("config.json", config);
        ContentResolver resolver = ContentResolver.wrap(provider);
        CapturingActivity activity = new CapturingActivity();
        ModelPackagePlugin plugin = selectedPlugin(activity, resolver);
        try {
            List<Map<String, Object>> files = new ArrayList<>();
            files.add(declaration("weights/model.gguf", weights));
            files.add(declaration("config.json", config));
            Reply reply = request(plugin, "verifyFiles", verifyArgs(files));
            assertNull(reply.error);
            assertEquals(Boolean.TRUE, reply.value);
            assertTrue("reply is status only, never file bytes",
                    reply.value instanceof Boolean);
            assertEquals(2, provider.opens.get());

            List<Map<String, Object>> wrong = new ArrayList<>(files);
            wrong.set(1, declaration("config.json", config.length, "0".repeat(64)));
            Reply mismatch = request(plugin, "verifyFiles", verifyArgs(wrong));
            assertNull(mismatch.error);
            assertEquals(Boolean.FALSE, mismatch.value);
        } finally {
            runTestOnUiThread(plugin::onDetachedFromActivity);
        }
    }

    /** Oversized and truncated streams are rejected even with a matching prefix. */
    public void testVerifyFilesRejectsSizeMismatchAndExtraBytes() throws Throwable {
        IntegrityPackageProvider provider = installIntegrityProvider();
        byte[] exact = knownBytes(8192);
        byte[] extra = knownBytes(8193); // exact declared length plus one byte
        provider.contents.put("weights/model.gguf", exact);
        provider.contents.put("weights/extra.gguf", extra);
        ContentResolver resolver = ContentResolver.wrap(provider);
        CapturingActivity activity = new CapturingActivity();
        ModelPackagePlugin plugin = selectedPlugin(activity, resolver);
        try {
            List<Map<String, Object>> tooShort = new ArrayList<>();
            tooShort.add(declaration("weights/model.gguf", 8191, digest(exact)));
            Reply shortReply = request(plugin, "verifyFiles", verifyArgs(tooShort));
            assertNull("a length mismatch replies false, not an error", shortReply.error);
            assertEquals(Boolean.FALSE, shortReply.value);

            List<Map<String, Object>> tooLong = new ArrayList<>();
            tooLong.add(declaration("weights/model.gguf", 8193, digest(exact)));
            Reply longReply = request(plugin, "verifyFiles", verifyArgs(tooLong));
            assertNull("a length mismatch replies false, not an error", longReply.error);
            assertEquals(Boolean.FALSE, longReply.value);

            List<Map<String, Object>> extraByte = new ArrayList<>();
            extraByte.add(declaration("weights/extra.gguf", 8192, digest(extra)));
            Reply extraReply = request(plugin, "verifyFiles", verifyArgs(extraByte));
            assertNull("an extra byte replies false, not an error", extraReply.error);
            assertEquals("extra byte past declared length is detected",
                    Boolean.FALSE, extraReply.value);
        } finally {
            runTestOnUiThread(plugin::onDetachedFromActivity);
        }
    }

    /** No selection, invalid declarations, and detach all fail closed. */
    public void testVerifyFilesFailsClosedWithoutSelectionOnInvalidInputAndAfterDetach()
            throws Throwable {
        IntegrityPackageProvider provider = installIntegrityProvider();
        provider.contents.put("weights/model.gguf", knownBytes(16));
        ContentResolver resolver = ContentResolver.wrap(provider);
        CapturingActivity activity = new CapturingActivity();
        ModelPackagePlugin plugin = new ModelPackagePlugin();
        runTestOnUiThread(() -> plugin.onAttachedToActivity(binding(activity)));
        List<Map<String, Object>> files = new ArrayList<>();
        files.add(declaration("weights/model.gguf", 16, digest(knownBytes(16))));
        Reply noSelection = request(plugin, "verifyFiles", verifyArgs(files));
        assertEquals("cancelled", noSelection.error);

        runTestOnUiThread(() -> plugin.onDetachedFromActivity());
        ModelPackagePlugin selected = selectedPlugin(activity, resolver);
        try {
            for (Map<String, Object> bad : new Map[] {
                    declaration("../weights/model.gguf", 16, digest(knownBytes(16))),
                    declaration("weights/model.gguf", 0, digest(knownBytes(16))),
                    declaration("weights/model.gguf", 16, "A".repeat(64)),
                    declaration("weights/model.gguf", 16, "abc"),
                    declaration("weights/model.gguf",
                            2L * 1024 * 1024 * 1024 + 1,
                            digest(knownBytes(16))),
            }) {
                List<Map<String, Object>> invalid = new ArrayList<>();
                invalid.add(bad);
                Reply reply = request(selected, "verifyFiles", verifyArgs(invalid));
                assertEquals("invalid declaration fails closed", "invalid", reply.error);
            }
            Reply empty = request(selected, "verifyFiles", verifyArgs(new ArrayList<>()));
            assertEquals("invalid", empty.error);
        } finally {
            runTestOnUiThread(selected::onDetachedFromActivity);
        }
        Reply afterDetach = request(selected, "verifyFiles", verifyArgs(files));
        assertEquals("detached", afterDetach.error);
    }

    /** Caller policy defaults preserve behavior and larger configured bounds are honored. */
    public void testVerifyFilesUsesCallerSuppliedResourcePolicy() throws Throwable {
        IntegrityPackageProvider provider = installIntegrityProvider();
        byte[] small = knownBytes(16);
        provider.contents.put("weights/model.gguf", small);
        provider.contents.put("config.json", knownBytes(8));
        ContentResolver resolver = ContentResolver.wrap(provider);
        CapturingActivity activity = new CapturingActivity();
        ModelPackagePlugin plugin = selectedPlugin(activity, resolver);
        try {
            List<Map<String, Object>> largeDeclaration = new ArrayList<>();
            long aboveDefault = 2L * 1024 * 1024 * 1024 + 1;
            largeDeclaration.add(declaration("weights/model.gguf", aboveDefault, digest(small)));
            Reply configured = request(plugin, "verifyFiles", verifyArgs(
                    largeDeclaration, 1, aboveDefault, aboveDefault));
            assertNull("configured limit accepts the declared policy bound", configured.error);
            assertEquals("actual stream still must match declared length", Boolean.FALSE, configured.value);

            List<Map<String, Object>> twoFiles = new ArrayList<>();
            twoFiles.add(declaration("weights/model.gguf", small));
            twoFiles.add(declaration("config.json", knownBytes(8)));
            Reply countLimited = request(plugin, "verifyFiles", verifyArgs(twoFiles, 1, 16, 24));
            assertEquals("file-count policy fails closed", "invalid", countLimited.error);
        } finally {
            runTestOnUiThread(plugin::onDetachedFromActivity);
        }
    }

    /** Missing, malformed, and non-positive policies are rejected. */
    public void testVerifyFilesRejectsInvalidResourcePolicy() throws Throwable {
        IntegrityPackageProvider provider = installIntegrityProvider();
        provider.contents.put("weights/model.gguf", knownBytes(16));
        ContentResolver resolver = ContentResolver.wrap(provider);
        CapturingActivity activity = new CapturingActivity();
        ModelPackagePlugin plugin = selectedPlugin(activity, resolver);
        try {
            List<Map<String, Object>> files = new ArrayList<>();
            files.add(declaration("weights/model.gguf", 16, digest(knownBytes(16))));
            Map<String, Object> missing = new HashMap<>();
            missing.put("files", files);
            Map<String, Object> nonPositive = verifyArgs(files, 1, 0, 16);
            Map<String, Object> floating = verifyArgs(files, 1, 16, 16);
            floating.put("maxFileBytes", 16.0);
            for (Map<String, Object> args : new Map[] {missing, nonPositive, floating}) {
                Reply reply = request(plugin, "verifyFiles", args);
                assertEquals("invalid policy fails closed", "invalid", reply.error);
            }
        } finally {
            runTestOnUiThread(plugin::onDetachedFromActivity);
        }
    }

    /**
     * A closed descriptor reports fd < 0 on older Android but throws on newer
     * SDKs; treat both as closed so the assertion tests plugin behavior, not
     * the platform's getFd() convention.
     */
    private static boolean descriptorClosed(ParcelFileDescriptor descriptor) {
        try {
            return descriptor.getFd() < 0;
        } catch (IllegalStateException alreadyClosed) {
            return true;
        }
    }

    /** Release/detach stop an in-flight stream, close it, and keep the slot busy. */
    public void testVerifyFilesReleaseAndDetachCancelInFlightStream() throws Throwable {
        for (boolean detach : new boolean[] {false, true}) {
            IntegrityPackageProvider provider = installIntegrityProvider();
            provider.contents.put("weights/model.gguf", knownBytes(9000));
            provider.openEntered = new CountDownLatch(1);
            provider.releaseOpen = new CountDownLatch(1);
            ContentResolver resolver = ContentResolver.wrap(provider);
            CapturingActivity activity = new CapturingActivity();
            ModelPackagePlugin plugin = selectedPlugin(activity, resolver);
            Reply verify = new Reply();
            List<Map<String, Object>> files = new ArrayList<>();
            files.add(declaration("weights/model.gguf", knownBytes(9000)));
            try {
                call(plugin, "verifyFiles", verifyArgs(files), verify);
                assertTrue("provider open started",
                        provider.openEntered.await(10, TimeUnit.SECONDS));
                if (detach) {
                    runTestOnUiThread(plugin::onDetachedFromActivity);
                } else {
                    Reply release = new Reply();
                    call(plugin, "release", null, release);
                    await(release);
                    assertNull(release.error);
                }
                Bundle args = ((android.test.InstrumentationTestRunner) getInstrumentation())
                        .getArguments();
                long limit = Math.min(1000L,
                        Long.parseLong(args.getString("axTimeoutMillis", "10000")));
                assertTrue("cancellation replies promptly while provider is held",
                        verify.done.await(limit, TimeUnit.MILLISECONDS));
                assertEquals(detach ? "detached" : "released", verify.error);
                assertEquals(1, verify.completions.get());

                Reply busy = new Reply();
                call(plugin, "selectDirectory", null, busy);
                await(busy);
                assertEquals("busy", busy.error);

                // The fixture publishes its descriptor only after the blocked
                // open returns; release it and confirm the late stream is closed.
                provider.releaseOpen.countDown();
                ParcelFileDescriptor descriptor = null;
                long deadline = SystemClock.uptimeMillis() + 5000;
                while (descriptor == null && SystemClock.uptimeMillis() < deadline) {
                    descriptor = provider.lastDescriptor.get();
                    if (descriptor == null) Thread.sleep(20);
                }
                assertNotNull("fixture descriptor was opened", descriptor);
                while (!descriptorClosed(descriptor) && SystemClock.uptimeMillis() < deadline) {
                    Thread.sleep(20);
                }
                assertTrue("late cancelled stream is closed", descriptorClosed(descriptor));
            } finally {
                provider.releaseOpen.countDown();
                runTestOnUiThread(plugin::onDetachedFromActivity);
            }
        }
    }
    static final String MODEL_ID = "synthetic-model";
    private static final String MANIFEST_PATH = "model_manifest.json";
    private static final String SIGNATURE_PATH = "model_manifest.sig";
    private static final String TERMS_PATH = "license/terms.txt";
    private static final String WEIGHTS_PATH = "weights/model.bin";

    final class StorageFixture implements AutoCloseable {
        final IntegrityPackageProvider provider = installIntegrityProvider();
        final CapturingActivity activity = new CapturingActivity();
        final File privateRoot;
        final File store;
        final boolean retainInTargetStore;
        final Map<String, Object> args;
        final List<Map<String, Object>> files;
        final byte[] manifest;
        final ModelPackagePlugin plugin;

        StorageFixture() throws Throwable {
            this(knownBytes(16501)); // Multiple 8 KiB reads plus a tail.
        }

        StorageFixture(byte[] weights) throws Throwable {
            this(weights, null,
                    "\ufeffSynthetic review terms.\n".getBytes(StandardCharsets.UTF_8),
                    null, null, null);
        }

        StorageFixture(File weightsFile, byte[] terms) throws Throwable {
            this(null, weightsFile, terms, null, null, null);
        }

        StorageFixture(
                File weightsFile, byte[] localManifest, String localTermsDigest,
                Map<String, byte[]> localTermsFiles) throws Throwable {
            this(null, weightsFile, null, localManifest, localTermsDigest,
                    localTermsFiles, false);
        }

        StorageFixture(
                File weightsFile, byte[] localManifest, String localTermsDigest,
                Map<String, byte[]> localTermsFiles,
                boolean retainInTargetStore) throws Throwable {
            this(null, weightsFile, null, localManifest, localTermsDigest, localTermsFiles,
                    retainInTargetStore);
        }

        private StorageFixture(
                byte[] weights, File weightsFile, byte[] terms,
                byte[] localManifest, String localTermsDigest,
                Map<String, byte[]> localTermsFiles) throws Throwable {
            this(weights, weightsFile, terms, localManifest, localTermsDigest,
                    localTermsFiles, false);
        }

        private StorageFixture(
                byte[] weights, File weightsFile, byte[] terms,
                byte[] localManifest, String localTermsDigest,
                Map<String, byte[]> localTermsFiles,
                boolean retainInTargetStore) throws Throwable {
            this.retainInTargetStore = retainInTargetStore;
            if (localManifest == null) {
                byte[] signature = knownBytes(64);
                String termsSha = digest(terms);
                long weightsSize = weights != null ? weights.length : weightsFile.length();
                String weightsSha = weights != null ? digest(weights) : digest(weightsFile);
                manifest = ("{\"id\":\"" + MODEL_ID + "\",\"files\":["
                        + manifestFile(TERMS_PATH, "terms", terms.length, termsSha) + ","
                        + manifestFile(WEIGHTS_PATH, "weights", weightsSize, weightsSha) + "],"
                        + "\"resources\":{\"storage_bytes\":" + (terms.length + weightsSize) + "},"
                        + "\"terms\":[{\"text_file\":\"" + TERMS_PATH + "\",\"text_sha256\":\""
                        + termsSha + "\"}]}").getBytes(StandardCharsets.UTF_8);
                provider.contents.put(MANIFEST_PATH, manifest);
                provider.contents.put(SIGNATURE_PATH, signature);
                provider.contents.put(TERMS_PATH, terms);
                if (weights != null) {
                    provider.contents.put(WEIGHTS_PATH, weights);
                } else {
                    provider.fileContents.put(WEIGHTS_PATH, weightsFile);
                }
                files = Arrays.asList(
                        declaration(WEIGHTS_PATH, weightsSize, weightsSha),
                        declaration(TERMS_PATH, terms));
                args = verifyArgs(files, 2, weightsSize, terms.length + weightsSize);
                args.put("manifestDigest", digest(manifest));
                args.put("signatureSha256", digest(signature));
                args.put("provenance", "deployment_signed");
                args.put("modelId", MODEL_ID);
                byte[] termsBody = terms.length >= 3
                        && terms[0] == (byte) 0xef && terms[1] == (byte) 0xbb
                        && terms[2] == (byte) 0xbf
                        ? Arrays.copyOfRange(terms, 3, terms.length)
                        : terms;
                args.put("termsDigest", digest((TERMS_PATH + ":" + termsSha + ":"
                        + digest(termsBody))
                        .getBytes(StandardCharsets.UTF_8)));
            } else {
                if (weightsFile == null || localTermsDigest == null || localTermsFiles == null) {
                    throw new IllegalArgumentException("incomplete user-local fixture");
                }
                manifest = Arrays.copyOf(localManifest, localManifest.length);
                JSONObject decoded = new JSONObject(
                        new String(manifest, StandardCharsets.UTF_8));
                JSONArray declarations = decoded.getJSONArray("files");
                List<Map<String, Object>> localFiles = new ArrayList<>();
                long totalBytes = 0;
                boolean weightDeclared = false;
                for (int i = 0; i < declarations.length(); i++) {
                    JSONObject declaration = declarations.getJSONObject(i);
                    String path = declaration.getString("path");
                    String role = declaration.getString("role");
                    long size = declaration.getLong("size_bytes");
                    String sha256 = declaration.getString("sha256");
                    if ("weights".equals(role)) {
                        assertFalse("duplicate local weight declaration", weightDeclared);
                        assertEquals(size, weightsFile.length());
                        assertEquals(sha256, digest(weightsFile));
                        provider.fileContents.put(path, weightsFile);
                        weightDeclared = true;
                    } else if ("terms".equals(role)) {
                        byte[] contents = localTermsFiles.get(path);
                        assertNotNull("missing local terms fixture", contents);
                        assertEquals(size, contents.length);
                        assertEquals(sha256, digest(contents));
                        provider.contents.put(path, contents);
                    } else {
                        throw new IllegalArgumentException("unsupported local fixture role");
                    }
                    localFiles.add(declaration(path, size, sha256));
                    totalBytes += size;
                }
                assertTrue("local fixture has no model weights", weightDeclared);
                provider.contents.put(MANIFEST_PATH, manifest);
                files = Collections.unmodifiableList(localFiles);
                args = verifyArgs(files, files.size(), 2L * 1024 * 1024 * 1024, totalBytes);
                args.put("manifestDigest", digest(manifest));
                args.put("provenance", "user_local");
                args.put("manifestBytes", manifest);
                args.put("modelId", decoded.getString("id"));
                args.put("termsDigest", localTermsDigest);
            }
            File rootDir = getInstrumentation().getTargetContext().getNoBackupFilesDir();
            if (retainInTargetStore) {
                privateRoot = rootDir;
                store = new File(privateRoot, "model-packages");
            } else {
                privateRoot = File.createTempFile("storage-test-", ".tmp", rootDir);
                assertTrue(privateRoot.delete() && privateRoot.mkdir());
                store = new File(privateRoot, "model-packages");
            }
            activity.testNoBackup = privateRoot;
            plugin = selectedPlugin(activity, ContentResolver.wrap(provider));
        }

        Map<String, Object> key() {
            return Collections.singletonMap("manifestDigest", args.get("manifestDigest"));
        }

        Map<String, Object> readArgs(String path, int limit) {
            Map<String, Object> request = new HashMap<>(key());
            request.put("path", path);
            request.put("maxBytes", limit);
            return request;
        }

        void assertUncommitted() throws Throwable {
            assertFalse(new File(store, ".staging").exists());
            assertFalse(new File(store, (String) args.get("manifestDigest")).exists());
            assertEquals(Collections.emptyList(), pageItems(succeeded(plugin, "listStored", null)));
        }

        @Override
        public void close() throws Exception {
            try {
                runTestOnUiThread(plugin::onDetachedFromActivity);
            } catch (Throwable failure) {
                if (failure instanceof Exception) throw (Exception) failure;
                if (failure instanceof Error) throw (Error) failure;
                throw new AssertionError(failure);
            }
            if (!retainInTargetStore) removeFixture(privateRoot);
        }
    }

    private static String manifestFile(String path, String role, long size, String hash) {
        return "{\"path\":\"" + path + "\",\"role\":\"" + role + "\",\"size_bytes\":" + size
                + ",\"sha256\":\"" + hash + "\"}";
    }

    private static void removeFixture(File dir) {
        File[] children = dir.listFiles();
        if (children != null) for (File child : children) removeFixture(child);
        assertTrue(!dir.exists() || dir.delete());
    }

    private Reply request(ModelPackagePlugin plugin, String method, Map<String, Object> args)
            throws Throwable {
        Reply reply = new Reply();
        call(plugin, method, args, reply);
        await(reply);
        return reply;
    }

    Object succeeded(ModelPackagePlugin plugin, String method, Map<String, Object> args)
            throws Throwable {
        Reply reply = request(plugin, method, args);
        assertNull(reply.error);
        return reply.value;
    }

    private List<?> pageItems(Object value) {
        assertTrue(value instanceof Map);
        Object items = ((Map<?, ?>) value).get("items");
        assertTrue(items instanceof List);
        return (List<?>) items;
    }

    private boolean pageHasMore(Object value) {
        assertTrue(value instanceof Map);
        Object hasMore = ((Map<?, ?>) value).get("hasMore");
        assertTrue(hasMore instanceof Boolean);
        return (Boolean) hasMore;
    }

    private String testDigest(int value) {
        return String.format(Locale.ROOT, "%064x", value);
    }

    private void createPackageMetadata(File store, String digest, String modelId,
            String signature, String terms) throws Exception {
        File target = new File(store, digest);
        assertTrue(target.mkdir());
        try (FileOutputStream output = new FileOutputStream(new File(target, "metadata"))) {
            output.write((modelId + "\n" + signature + "\n" + terms + "\ndeployment_signed")
                    .getBytes(StandardCharsets.UTF_8));
        }
    }

    private void createLegacyPackageMetadata(File store, String digest, String modelId,
            String signature, String terms) throws Exception {
        File target = new File(store, digest);
        assertTrue(target.mkdir());
        try (FileOutputStream output = new FileOutputStream(new File(target, "metadata"))) {
            output.write((modelId + "\n" + signature + "\n" + terms)
                    .getBytes(StandardCharsets.UTF_8));
        }
    }

    private String readMetadataText(File store, String digest) throws Exception {
        return new String(java.nio.file.Files.readAllBytes(
                new File(store, digest + "/metadata").toPath()), StandardCharsets.UTF_8);
    }

    private void writeOperationJournal(File store, String operation, String digest)
            throws Exception {
        try (FileOutputStream output = new FileOutputStream(new File(store, ".index-operation"))) {
            output.write((operation + "\n" + digest + "\n").getBytes(StandardCharsets.UTF_8));
            output.getFD().sync();
        }
    }

    private void insertIndexRow(File store, String digest, String modelId,
            String signature, String terms) {
        SQLiteDatabase database = SQLiteDatabase.openOrCreateDatabase(
                new File(store, "packages.db"), null);
        try {
            ContentValues values = new ContentValues();
            values.put("manifest_digest", digest);
            values.put("model_id", modelId);
            values.put("signature_sha256", signature);
            values.put("terms_digest", terms);
            values.put("provenance", "deployment_signed");
            database.insertOrThrow("stored_packages", null, values);
        } finally {
            database.close();
        }
    }

    private void createV1Index(File store, String digest, String modelId,
            String signature, String terms) throws Exception {
        SQLiteDatabase database = SQLiteDatabase.openOrCreateDatabase(
                new File(store, "packages.db"), null);
        try {
            database.execSQL("CREATE TABLE stored_packages ("
                    + "manifest_digest TEXT PRIMARY KEY NOT NULL, "
                    + "model_id TEXT NOT NULL, "
                    + "signature_sha256 TEXT NOT NULL, "
                    + "terms_digest TEXT NOT NULL)");
            ContentValues values = new ContentValues();
            values.put("manifest_digest", digest);
            values.put("model_id", modelId);
            values.put("signature_sha256", signature);
            values.put("terms_digest", terms);
            database.insertOrThrow("stored_packages", null, values);
            database.setVersion(1);
        } finally {
            database.close();
        }
    }

    private void deleteIndexRow(File store, String digest) {
        SQLiteDatabase database = SQLiteDatabase.openOrCreateDatabase(
                new File(store, "packages.db"), null);
        try {
            database.delete("stored_packages", "manifest_digest = ?", new String[] {digest});
        } finally {
            database.close();
        }
    }

    private boolean hasDigest(List<?> rows, String digest) {
        for (Object row : rows) {
            if (digest.equals(((Map<?, ?>) row).get("manifestDigest"))) return true;
        }
        return false;
    }

    public void testStorePackageRecoverListReadAndDeleteWithoutSaf() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            byte[] terms = f.provider.contents.get(TERMS_PATH);
            Map<String, Object> safRead = new HashMap<>();
            safRead.put("maxBytes", 20000);
            safRead.put("path", WEIGHTS_PATH);
            assertEquals("read_failed", request(f.plugin, "readFile", safRead).error);
            assertEquals("only the manifest was opened to check the terms role", 1, f.provider.opens.get());
            safRead.put("path", TERMS_PATH);
            assertTrue(Arrays.equals(terms, (byte[]) succeeded(f.plugin, "readFile", safRead)));
            // Simulate interrupted copy and interrupted deletion from a previous instance.
            for (String name : new String[] {".staging", ".tombstone"}) {
                File abandoned = new File(f.store, name + "/package");
                assertTrue(abandoned.mkdirs());
                assertTrue(new File(abandoned, MANIFEST_PATH).createNewFile());
            }
            assertEquals(Collections.emptyList(), pageItems(succeeded(f.plugin, "listStored", null)));
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
            assertFalse(new File(f.store, ".staging").exists());
            assertFalse(new File(f.store, ".tombstone").exists());

            int opens = f.provider.opens.get();
            succeeded(f.plugin, "release", null);
            runTestOnUiThread(f.plugin::onDetachedFromActivity);
            ModelPackagePlugin restored = new ModelPackagePlugin();
            runTestOnUiThread(() -> restored.onAttachedToActivity(binding(f.activity)));
            try {
                Map<String, Object> metadata = new HashMap<>(f.key());
                for (String key : new String[] {"modelId", "signatureSha256", "termsDigest",
                        "provenance"}) {
                    metadata.put(key, f.args.get(key));
                }
                Object firstPage = succeeded(restored, "listStored", null);
                assertEquals(Collections.singletonList(metadata), pageItems(firstPage));
                assertFalse(pageHasMore(firstPage));
                Object endPage = succeeded(restored, "listStored",
                        Collections.singletonMap("afterManifestDigest", f.args.get("manifestDigest")));
                assertEquals(Collections.emptyList(), pageItems(endPage));
                assertFalse(pageHasMore(endPage));
                for (String path : new String[] {MANIFEST_PATH, SIGNATURE_PATH, TERMS_PATH}) {
                    byte[] expected = f.provider.contents.get(path);
                    assertTrue("bounded review metadata matches", Arrays.equals(expected,
                            (byte[]) succeeded(restored, "readStoredFile", f.readArgs(path, expected.length))));
                }
                assertEquals("read_failed", request(restored, "readStoredFile",
                        f.readArgs(TERMS_PATH, 1)).error);
                assertEquals("read_failed", request(restored, "readStoredFile",
                        f.readArgs(WEIGHTS_PATH, 16501)).error);
                assertEquals("invalid", request(restored, "readStoredFile", f.readArgs("../metadata", 64)).error);
                assertEquals("invalid", request(restored, "readStoredFile", f.readArgs(MANIFEST_PATH,
                        ModelPackageStore.MAX_REQUEST_BYTES + 1)).error);
                assertEquals(Boolean.TRUE, succeeded(restored, "deleteStored", f.key()));
                assertFalse(new File(f.store, ".tombstone").exists());
                assertEquals(Collections.emptyList(), pageItems(succeeded(restored, "listStored", null)));
                assertEquals("read_failed", request(restored, "readStoredFile",
                        f.readArgs(MANIFEST_PATH, 4096)).error);
                assertEquals(Boolean.FALSE, succeeded(restored, "deleteStored", f.key()));
                assertEquals("stored operations do not open SAF", opens, f.provider.opens.get());
            } finally {
                runTestOnUiThread(restored::onDetachedFromActivity);
            }
        }
    }

    public void testRuntimeWeightLeaseVerifiesBytesAndPreventsDeleteRace() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
            ModelPackageStore store = new ModelPackageStore();
            StoreOperation operation = new StoreOperation();
            String digest = (String) f.args.get("manifestDigest");
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, digest, MODEL_ID, (String) f.args.get("termsDigest"),
                    ModelPackageStore.Provenance.DEPLOYMENT_SIGNED, operation);
            try {
                assertTrue(lease.getDescriptor().getFd() >= 0);
                assertEquals(digest, lease.getManifestDigest());
                assertEquals(MODEL_ID, lease.getModelId());
                assertEquals(f.args.get("termsDigest"), lease.getTermsDigest());
                assertEquals(ModelPackageStore.Provenance.DEPLOYMENT_SIGNED,
                        lease.getProvenance());
                assertEquals("busy", request(f.plugin, "deleteStored", f.key()).error);
                assertTrue(new File(f.store, digest + "/package/" + WEIGHTS_PATH).isFile());
            } finally {
                lease.close();
            }
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "deleteStored", f.key()));
        }
    }

    public void testRuntimeWeightHashMismatchReleasesStoreLease() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
            String digest = (String) f.args.get("manifestDigest");
            File weights = new File(f.store, digest + "/package/" + WEIGHTS_PATH);
            try (RandomAccessFile file = new RandomAccessFile(weights, "rw")) {
                int first = file.read();
                file.seek(0);
                file.write(first ^ 0xff);
            }
            ModelPackageStore store = new ModelPackageStore();
            try {
                store.openRuntimeWeight(f.privateRoot, digest, MODEL_ID,
                        (String) f.args.get("termsDigest"), new StoreOperation());
                fail("changed model bytes must fail closed");
            } catch (ModelPackageStore.IntegrityMismatch expected) {
                assertEquals(Boolean.TRUE, succeeded(f.plugin, "deleteStored", f.key()));
            }
        }
    }

    public void testIndexedListUsesBoundedKeysetPagesAndDeletesRows() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            assertTrue(pageItems(succeeded(f.plugin, "listStored", null)).isEmpty());
            String signature = (String) f.args.get("signatureSha256");
            String terms = (String) f.args.get("termsDigest");
            SQLiteDatabase database = SQLiteDatabase.openOrCreateDatabase(
                    new File(f.store, "packages.db"), null);
            try {
                for (int i = 66; i >= 1; i--) {
                    String digest = testDigest(i);
                    String modelId = "page-model-" + i;
                    createPackageMetadata(f.store, digest, modelId, signature, terms);
                    ContentValues values = new ContentValues();
                    values.put("manifest_digest", digest);
                    values.put("model_id", modelId);
                    values.put("signature_sha256", signature);
                    values.put("terms_digest", terms);
                    values.put("provenance", "deployment_signed");
                    database.insertOrThrow("stored_packages", null, values);
                }
            } finally {
                database.close();
            }

            Map<?, ?> first = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            List<?> firstItems = pageItems(first);
            assertEquals(64, firstItems.size());
            assertTrue(pageHasMore(first));
            for (int i = 0; i < firstItems.size(); i++) {
                assertEquals(testDigest(i + 1),
                        ((Map<?, ?>) firstItems.get(i)).get("manifestDigest"));
            }
            String after = (String) ((Map<?, ?>) firstItems.get(63)).get("manifestDigest");
            Map<?, ?> second = (Map<?, ?>) succeeded(f.plugin, "listStored",
                    Collections.singletonMap("afterManifestDigest", after));
            assertEquals(2, pageItems(second).size());
            assertFalse(pageHasMore(second));
            assertEquals(testDigest(65),
                    ((Map<?, ?>) pageItems(second).get(0)).get("manifestDigest"));
            assertEquals(testDigest(66),
                    ((Map<?, ?>) pageItems(second).get(1)).get("manifestDigest"));

            Map<String, Object> delete = Collections.singletonMap("manifestDigest", testDigest(65));
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "deleteStored", delete));
            Map<?, ?> afterDelete = (Map<?, ?>) succeeded(f.plugin, "listStored",
                    Collections.singletonMap("afterManifestDigest", after));
            assertEquals(Collections.singletonList(
                    ((Map<?, ?>) pageItems(second).get(1))), pageItems(afterDelete));
            assertFalse(pageHasMore(afterDelete));
        }
    }

    public void testIndexMigrationAndJournalRecovery() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            String signature = (String) f.args.get("signatureSha256");
            String terms = (String) f.args.get("termsDigest");
            String legacy = testDigest(101);
            // Legacy package data predates the first operation that creates the store.
            assertTrue(f.store.mkdir());
            createLegacyPackageMetadata(f.store, legacy, "legacy-model", signature, terms);
            Map<?, ?> migrated = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(migrated).size());
            Map<?, ?> legacyRow = (Map<?, ?>) pageItems(migrated).get(0);
            assertEquals("legacy-model", legacyRow.get("modelId"));
            assertEquals(signature, legacyRow.get("signatureSha256"));
            assertEquals("deployment_signed", legacyRow.get("provenance"));
            assertEquals("legacy-model\n" + signature + "\n" + terms
                    + "\ndeployment_signed", readMetadataText(f.store, legacy));

            // Store: journal written before rename. No target or index row exists.
            String pendingStore = testDigest(102);
            writeOperationJournal(f.store, "store", pendingStore);
            Map<?, ?> beforeRenameStore = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(beforeRenameStore).size());
            assertFalse(new File(f.store, ".index-operation").exists());

            // Store: target renamed, but its index row has not yet been inserted.
            String renamedStore = testDigest(103);
            createPackageMetadata(f.store, renamedStore, "renamed-model", signature, terms);
            writeOperationJournal(f.store, "store", renamedStore);
            Map<?, ?> afterRenameStore = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(2, pageItems(afterRenameStore).size());
            assertTrue(hasDigest(pageItems(afterRenameStore), renamedStore));

            // Store: index insert committed, but the journal has not been removed.
            String indexedStore = testDigest(104);
            createPackageMetadata(f.store, indexedStore, "indexed-model", signature, terms);
            insertIndexRow(f.store, indexedStore, "indexed-model", signature, terms);
            writeOperationJournal(f.store, "store", indexedStore);
            Map<?, ?> afterIndexStore = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(3, pageItems(afterIndexStore).size());
            assertTrue(hasDigest(pageItems(afterIndexStore), indexedStore));

            // Delete: journal written before rename; the original target remains.
            writeOperationJournal(f.store, "delete", legacy);
            Map<?, ?> beforeRenameDelete = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(3, pageItems(beforeRenameDelete).size());
            assertTrue(hasDigest(pageItems(beforeRenameDelete), legacy));

            // Delete: target moved to tombstone, but its index row is still present.
            assertTrue(new File(f.store, renamedStore).renameTo(new File(f.store, ".tombstone")));
            writeOperationJournal(f.store, "delete", renamedStore);
            Map<?, ?> afterRenameDelete = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(2, pageItems(afterRenameDelete).size());
            assertFalse(hasDigest(pageItems(afterRenameDelete), renamedStore));
            assertFalse(new File(f.store, ".tombstone").exists());

            // Delete: row removed and tombstone remains while the journal is pending.
            assertTrue(new File(f.store, indexedStore).renameTo(new File(f.store, ".tombstone")));
            deleteIndexRow(f.store, indexedStore);
            writeOperationJournal(f.store, "delete", indexedStore);
            Map<?, ?> afterIndexDelete = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(afterIndexDelete).size());
            assertFalse(hasDigest(pageItems(afterIndexDelete), indexedStore));
            assertFalse(new File(f.store, ".tombstone").exists());

            // Delete: physical cleanup completed before the journal was removed.
            writeOperationJournal(f.store, "delete", renamedStore);
            Map<?, ?> afterCleanupDelete = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(afterCleanupDelete).size());
            assertFalse(new File(f.store, ".index-operation").exists());

            // A crash while writing the temporary marker/copy leaves only disposable state.
            File abandoned = new File(f.store, ".staging/package/partial");
            assertTrue(abandoned.getParentFile().mkdirs());
            assertTrue(abandoned.createNewFile());
            try (FileOutputStream output = new FileOutputStream(
                    new File(f.store, ".index-operation.tmp"))) {
                output.write("partial".getBytes(StandardCharsets.UTF_8));
            }
            Map<?, ?> afterTempRecovery = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(afterTempRecovery).size());
            assertFalse(new File(f.store, ".staging").exists());
            assertFalse(new File(f.store, ".index-operation.tmp").exists());
        }
    }

    public void testV1IndexAndMetadataMigrateToDeploymentSigned() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            String signature = (String) f.args.get("signatureSha256");
            String terms = (String) f.args.get("termsDigest");
            String digest = testDigest(201);
            assertTrue(f.store.mkdir());
            createLegacyPackageMetadata(f.store, digest, "legacy-v1", signature, terms);
            createV1Index(f.store, digest, "legacy-v1", signature, terms);
            Map<?, ?> page = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(page).size());
            Map<?, ?> row = (Map<?, ?>) pageItems(page).get(0);
            assertEquals("legacy-v1", row.get("modelId"));
            assertEquals(signature, row.get("signatureSha256"));
            assertEquals(terms, row.get("termsDigest"));
            assertEquals("deployment_signed", row.get("provenance"));
            assertEquals("legacy-v1\n" + signature + "\n" + terms
                    + "\ndeployment_signed", readMetadataText(f.store, digest));
            SQLiteDatabase database = SQLiteDatabase.openOrCreateDatabase(
                    new File(f.store, "packages.db"), null);
            try {
                assertEquals(2, database.getVersion());
                try (Cursor cursor = database.rawQuery(
                        "SELECT signature_sha256, provenance FROM stored_packages "
                                + "WHERE manifest_digest = ?", new String[] {digest})) {
                    assertTrue(cursor.moveToFirst());
                    assertEquals(signature, cursor.getString(0));
                    assertEquals("deployment_signed", cursor.getString(1));
                    assertFalse(cursor.moveToNext());
                }
            } finally {
                database.close();
            }
        }
    }

    public void testUserLocalPackageNeedsNoSignatureAndIsLeasable() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            Map<String, Object> localArgs = new HashMap<>(f.args);
            localArgs.put("provenance", "user_local");
            localArgs.remove("signatureSha256");
            localArgs.put("manifestBytes", f.manifest);
            f.provider.contents.remove(SIGNATURE_PATH);
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", localArgs));
            Map<?, ?> page = (Map<?, ?>) succeeded(f.plugin, "listStored", null);
            assertEquals(1, pageItems(page).size());
            Map<?, ?> row = (Map<?, ?>) pageItems(page).get(0);
            assertEquals(localArgs.get("manifestDigest"), row.get("manifestDigest"));
            assertEquals("user_local", row.get("provenance"));
            assertTrue(row.containsKey("signatureSha256"));
            assertNull(row.get("signatureSha256"));
            assertTrue(row.containsKey("provenance"));
            String digest = (String) localArgs.get("manifestDigest");
            String terms = (String) localArgs.get("termsDigest");
            assertEquals(MODEL_ID + "\n\n" + terms + "\nuser_local",
                    readMetadataText(f.store, digest));
            byte[] termsBytes = f.provider.contents.get(TERMS_PATH);
            assertTrue(Arrays.equals(termsBytes, (byte[]) succeeded(f.plugin,
                    "readStoredFile", f.readArgs(TERMS_PATH, termsBytes.length))));
            assertEquals("read_failed", request(f.plugin, "readStoredFile",
                    f.readArgs(SIGNATURE_PATH, 64)).error);
            ModelPackageStore store = new ModelPackageStore();
            StoreOperation operation = new StoreOperation();
            try {
                store.openRuntimeWeight(f.privateRoot, digest, MODEL_ID, terms,
                        ModelPackageStore.Provenance.DEPLOYMENT_SIGNED, operation);
                fail("signed admission must reject a user-local package");
            } catch (IllegalArgumentException expected) {
                // Provenance mismatch rejects before opening a lease.
            }
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, digest, MODEL_ID, terms,
                    ModelPackageStore.Provenance.USER_LOCAL, operation);
            try {
                assertTrue(lease.getDescriptor().getFd() >= 0);
                assertEquals(ModelPackageStore.Provenance.USER_LOCAL,
                        lease.getProvenance());
            } finally {
                lease.close();
            }
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "deleteStored", f.key()));
        }
    }

    public void testCurrentReadsRejectLegacyMetadataAfterMigration() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
            String digest = (String) f.args.get("manifestDigest");
            String signature = (String) f.args.get("signatureSha256");
            String terms = (String) f.args.get("termsDigest");
            try (FileOutputStream output = new FileOutputStream(
                    new File(f.store, digest + "/metadata"))) {
                output.write((MODEL_ID + "\n" + signature + "\n" + terms)
                        .getBytes(StandardCharsets.UTF_8));
            }
            assertEquals("read_failed", request(f.plugin, "readStoredFile",
                    f.readArgs(SIGNATURE_PATH, 64)).error);
            ModelPackageStore store = new ModelPackageStore();
            try {
                store.openRuntimeWeight(f.privateRoot, digest, MODEL_ID, terms,
                        ModelPackageStore.Provenance.DEPLOYMENT_SIGNED,
                        new StoreOperation());
                fail("legacy metadata must not be read after migration");
            } catch (IllegalArgumentException expected) {
                // Current reads require the migrated provenance metadata format.
            }
        }
    }

    public void testStorePackageRejectsInvalidRequestsBeforeOpeningProvider() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            for (Object[] mutation : new Object[][] {
                    {"manifestDigest", "../package"}, {"signatureSha256", 1},
                    {"termsDigest", "A" + f.args.get("termsDigest").toString().substring(1)},
                    {"provenance", "unknown"}, {"provenance", null},
                    {"provenance", "user_local"}, {"signatureSha256", null},
                    {"modelId", "Bad id"}, {"maxFiles", 1}, {"maxFileBytes", 32},
                    {"maxTotalBytes", 16501}, {"files", "not a list"}, {"consent", true},
                    {"files", Arrays.asList(f.files.get(0), f.files.get(0))},
                    {"files", Arrays.asList(f.files.get(0), declaration("WEIGHTS/model.bin", knownBytes(1)))},
                    {"files", Arrays.asList(f.files.get(0), declaration("weights", knownBytes(1)))},
                    {"files", Arrays.asList(f.files.get(0), declaration("model_manifest.sig/x", knownBytes(1)))},
                    {"files", Arrays.asList(f.files.get(0), declaration("MODEL_MANIFEST.JSON", knownBytes(1)))},
            }) {
                Map<String, Object> invalid = new HashMap<>(f.args);
                invalid.put((String) mutation[0], mutation[1]);
                assertEquals("invalid", request(f.plugin, "storePackage", invalid).error);
            }
            Map<String, Object> missingProvenance = new HashMap<>(f.args);
            missingProvenance.remove("provenance");
            assertEquals("invalid", request(f.plugin, "storePackage", missingProvenance).error);
            assertEquals(0, f.provider.opens.get());
            f.assertUncommitted();
        }
    }

    public void testStorePackageRejectsMismatchesAndDoesNotOverwrite() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            for (Object[] mutation : new Object[][] {
                    {"manifestDigest", digest(knownBytes(1))}, {"signatureSha256", digest(knownBytes(1))},
                    {"termsDigest", digest(knownBytes(1))}, {"modelId", "other-model"},
                    {"files", Collections.singletonList(f.files.get(0))},
            }) {
                Map<String, Object> invalid = new HashMap<>(f.args);
                invalid.put((String) mutation[0], mutation[1]);
                assertEquals("store_failed", request(f.plugin, "storePackage", invalid).error);
                f.assertUncommitted();
            }
            byte[] manifest = f.provider.contents.get(MANIFEST_PATH);
            byte[] duplicate = ("{\"id\":\"" + MODEL_ID + "\"," +
                    new String(manifest, StandardCharsets.UTF_8).substring(1))
                    .getBytes(StandardCharsets.UTF_8);
            f.provider.contents.put(MANIFEST_PATH, duplicate);
            Map<String, Object> duplicateManifest = new HashMap<>(f.args);
            duplicateManifest.put("manifestDigest", digest(duplicate));
            assertEquals("store_failed", request(f.plugin, "storePackage", duplicateManifest).error);
            f.assertUncommitted();
            f.provider.contents.put(MANIFEST_PATH, manifest);
            String manifestText = new String(manifest, StandardCharsets.UTF_8);
            for (String[] mutation : new String[][] {
                    {TERMS_PATH, "terms", "weights"},
                    {WEIGHTS_PATH, "weights", "terms"},
            }) {
                String roleKey = "\"path\":\"" + mutation[0] + "\",\"role\":\"";
                String from = roleKey + mutation[1] + "\"";
                String to = roleKey + mutation[2] + "\"";
                assertTrue(manifestText.contains(from));
                byte[] wrongRole = manifestText.replace(from, to).getBytes(StandardCharsets.UTF_8);
                f.provider.contents.put(MANIFEST_PATH, wrongRole);
                Map<String, Object> wrongRoleArgs = new HashMap<>(f.args);
                wrongRoleArgs.put("manifestDigest", digest(wrongRole));
                assertEquals("store_failed", request(f.plugin, "storePackage", wrongRoleArgs).error);
                f.assertUncommitted();
            }
            f.provider.contents.put(MANIFEST_PATH, manifest);
            byte[] signature = f.provider.contents.put(SIGNATURE_PATH, knownBytes(65));
            Map<String, Object> longSignature = new HashMap<>(f.args);
            longSignature.put("signatureSha256", digest(knownBytes(65)));
            assertEquals("store_failed", request(f.plugin, "storePackage", longSignature).error);
            f.assertUncommitted();
            f.provider.contents.put(SIGNATURE_PATH, signature);
            byte[] weights = f.provider.contents.remove(WEIGHTS_PATH);
            assertEquals("store_failed", request(f.plugin, "storePackage", f.args).error);
            f.assertUncommitted();
            for (byte[] wrong : new byte[][] {new byte[weights.length], knownBytes(weights.length - 1),
                    knownBytes(weights.length + 1)}) {
                f.provider.contents.put(WEIGHTS_PATH, wrong);
                assertEquals("store_failed", request(f.plugin, "storePackage", f.args).error);
                f.assertUncommitted();
            }
            f.provider.contents.put(WEIGHTS_PATH, weights);
            File target = new File(f.store, (String) f.args.get("manifestDigest"));
            assertTrue(target.mkdir());
            int before = f.provider.opens.get();
            assertEquals("store_failed", request(f.plugin, "storePackage", f.args).error);
            assertEquals(before, f.provider.opens.get());
            assertTrue(target.delete());
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
            before = f.provider.opens.get();
            assertEquals("store_failed", request(f.plugin, "storePackage", f.args).error);
            assertEquals(before, f.provider.opens.get());
            try (DataInputStream input = new DataInputStream(
                    new FileInputStream(new File(target, "package/" + WEIGHTS_PATH)))) {
                byte[] copied = new byte[weights.length];
                input.readFully(copied);
                assertTrue(Arrays.equals(weights, copied));
                assertEquals(-1, input.read());
            }
        }
    }

    public void testStorePackageAcceptsSingleLeadingBomManifest() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            byte[] plain = f.provider.contents.get(MANIFEST_PATH);
            byte[] bomManifest = new byte[plain.length + 3];
            bomManifest[0] = (byte) 0xEF;
            bomManifest[1] = (byte) 0xBB;
            bomManifest[2] = (byte) 0xBF;
            System.arraycopy(plain, 0, bomManifest, 3, plain.length);
            f.provider.contents.put(MANIFEST_PATH, bomManifest);
            Map<String, Object> bomArgs = new HashMap<>(f.args);
            bomArgs.put("manifestDigest", digest(bomManifest));
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", bomArgs));
            assertFalse(new File(f.store, ".staging").exists());
            Map<String, Object> key =
                    Collections.singletonMap("manifestDigest", digest(bomManifest));
            Map<String, Object> manifestRead = new HashMap<>(key);
            manifestRead.put("path", MANIFEST_PATH);
            manifestRead.put("maxBytes", bomManifest.length);
            assertTrue("raw manifest bytes stay the digest identity", Arrays.equals(bomManifest,
                    (byte[]) succeeded(f.plugin, "readStoredFile", manifestRead)));
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "deleteStored", key));
            assertEquals(Collections.emptyList(), pageItems(succeeded(f.plugin, "listStored", null)));
        }
    }

    public void testAbandonedRecoveryOnListPreservesCommitted() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
            File committed = new File(f.store, (String) f.args.get("manifestDigest"));
            assertTrue(committed.isDirectory());
            for (String name : new String[] {".staging", ".tombstone"}) {
                File abandoned = new File(f.store, name + "/package");
                assertTrue(abandoned.mkdirs());
                assertTrue(new File(abandoned, MANIFEST_PATH).createNewFile());
            }
            assertEquals(1, pageItems(succeeded(f.plugin, "listStored", null)).size());
            assertFalse(new File(f.store, ".staging").exists());
            assertFalse(new File(f.store, ".tombstone").exists());
            assertTrue("committed digest is never touched", committed.isDirectory());
            byte[] manifest = f.provider.contents.get(MANIFEST_PATH);
            assertTrue(Arrays.equals(manifest,
                    (byte[]) succeeded(f.plugin, "readStoredFile",
                            f.readArgs(MANIFEST_PATH, manifest.length))));
        }
    }

    public void testDeleteTombstoneCleanupFailureRetainsJournalForRecovery() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            File tombstonePayload = new File(new File(f.store, ".tombstone"), "package");

            try {
                assertEquals(Boolean.TRUE, succeeded(f.plugin, "storePackage", f.args));
                String digest = (String) f.args.get("manifestDigest");
                File target = new File(f.store, digest);
                assertTrue(target.isDirectory());
                // Deny write on the payload so recursive tombstone cleanup cannot
                // remove its children; the directory remains listable.
                assertTrue(new File(target, "package").setWritable(false, false));
                Reply delete = request(f.plugin, "deleteStored", f.key());
                assertEquals("delete_failed", delete.error);
                assertNull(delete.value);
                // Durable recovery state remains: journal plus tombstone, with the
                // target already renamed away from its live name.
                assertTrue(new File(f.store, ".index-operation").exists());
                assertTrue(new File(f.store, ".tombstone").exists());
                assertTrue(new File(tombstonePayload, MANIFEST_PATH).isFile());
                assertFalse(target.exists());
                // Restore permissions so the next storage operation can retry cleanup.
                assertTrue(tombstonePayload.setWritable(true, false));
                Object listed = succeeded(f.plugin, "listStored", null);
                assertEquals(Collections.emptyList(), pageItems(listed));
                assertFalse(new File(f.store, ".tombstone").exists());
                assertFalse(new File(f.store, ".index-operation").exists());
                assertFalse(new File(f.store, digest).exists());
            } finally {
                // Best-effort permission restore before fixture cleanup.
                tombstonePayload.setWritable(true, false);
                new File(new File(f.store, (String) f.args.get("manifestDigest")), "package")
                        .setWritable(true, false);
            }
        }
    }

    public void testReleaseCancelsStoreAndRemovesPrivateStaging() throws Throwable {
        try (StorageFixture f = new StorageFixture()) {
            f.provider.blockPath = WEIGHTS_PATH;
            f.provider.openEntered = new CountDownLatch(1);
            f.provider.releaseOpen = new CountDownLatch(1);
            Reply store = new Reply();

            try {
                call(f.plugin, "storePackage", f.args, store);
                assertTrue("provider reached final copy", f.provider.openEntered.await(10, TimeUnit.SECONDS));
                assertTrue(new File(f.store, ".staging/package/" + TERMS_PATH).isFile());
                succeeded(f.plugin, "release", null);
                await(store);
                assertEquals("released", store.error);
                assertEquals("busy", request(f.plugin, "listStored", null).error);
            } finally {
                f.provider.releaseOpen.countDown();
                long deadline = SystemClock.uptimeMillis() + 10000;
                Reply list;
                do {
                    list = request(f.plugin, "listStored", null);
                    if (!"busy".equals(list.error)) break;
                    Thread.sleep(20);
                } while (SystemClock.uptimeMillis() < deadline);
                assertNull(list.error);
                assertEquals(1, store.completions.get());
                assertTrue(descriptorClosed(f.provider.lastDescriptor.get()));
                f.assertUncommitted();
            }
        }
    }
}
