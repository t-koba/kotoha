package org.kotoha.app;

import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.SystemClock;
import android.provider.DocumentsContract;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Exercise the API 35 emulator's DocumentsUI and external storage provider.
 * The monitor hints the starting folder but never supplies a result.
 */
@SuppressWarnings("deprecation")
public final class PlamoImportFlowTest extends MainActivityTestBase {
    private static final String FOLDER = "KotohaFixture";
    private static final long LONG_OPERATION_TIMEOUT_MILLIS = 600_000L;
    private static final String MODEL_SHA256 =
            "70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6";
    private static final long ENGLISH_TERMS_SIZE = 14585L;
    private static final String ENGLISH_TERMS_SHA256 =
            "0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7";
    private static final long JAPANESE_TERMS_SIZE = 15669L;
    private static final String JAPANESE_TERMS_SHA256 =
            "835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a";
    private static final String IMPORT_LABEL = "Import PLaMo from a local folder";
    private static final String TERMS_TITLE = "Terms for PLaMo 3 Translate 0.8B Q4_K_M";
    private static final String PACKAGE_ID = "Package ID: plamo-3-translate-0.8b";
    private static final String USER_LOCAL_PROVENANCE =
            "Kotoha supports personal use only for this local package. No publisher signature"
            + " was verified. Matching hashes do not prove identity, usage rights or translation quality.";
    private static final String VERIFIED_TERMS = "Declared terms files verified before review: 2.";
    private static final String MODEL_DIGEST_LINE =
            "File plamo-3-translate-0.8b-Q4_K_M.gguf: 573126848 bytes, SHA-256 " + MODEL_SHA256;
    private static final String ENGLISH_TERMS_DIGEST_LINE =
            "File LICENSE/en: 14585 bytes, SHA-256 " + ENGLISH_TERMS_SHA256;
    private static final String JAPANESE_TERMS_DIGEST_LINE =
            "File LICENSE/ja: 15669 bytes, SHA-256 " + JAPANESE_TERMS_SHA256;
    private static final String ACCEPT = "Accept for this session";
    private static final String SESSION_ACTIVE =
            "You accepted the terms for plamo-3-translate-0.8b for this session only.";
    private static final String COPY = "Copy model package";
    private static final String COPY_CONSENT_TITLE = "Copy this model package to this app?";
    private static final String COPY_SUCCESS =
            "Model package copied to private app storage. Translation permission has not"
            + " changed.";
    private static final String VERIFY = "Verify model files";
    private static final String INTEGRITY_TITLE = "Stream and hash declared model files?";
    private static final String INTEGRITY_CONFIRM = "Stream and hash";
    private static final String INTEGRITY_SUCCESS =
            "Declared model files matched their manifest digests. This check does not grant"
            + " translation permission.";
    private static final String BINDING_ACTIVE =
            "The verified files match the model you reviewed for this session.";
    private static final String RUNTIME_USE_ALLOW = "Allow on-device translation";
    private static final String RUNTIME_USE_ACTIVE =
            "On-device translation is allowed for this session's reviewed model."
            + " Withdraw it any time below.";

    public PlamoImportFlowTest() {
        super(/* stageDiagnostics= */ true);
    }

    public void testSelectedFolderImportCopyAndFreshSelection() throws Exception {
        Context context = getInstrumentation().getTargetContext();
        File staged = new File(context.getFilesDir(), "plamo");
        File englishTermsFile = new File(staged, "LICENSE/en");
        File japaneseTermsFile = new File(staged, "LICENSE/ja");
        assertTrue("stage=plamo-english-terms-missing", englishTermsFile.isFile());
        assertTrue("stage=plamo-japanese-terms-missing", japaneseTermsFile.isFile());
        byte[] englishTerms = Files.readAllBytes(englishTermsFile.toPath());
        byte[] japaneseTerms = Files.readAllBytes(japaneseTermsFile.toPath());
        assertEquals("stage=plamo-english-terms-size", ENGLISH_TERMS_SIZE,
                (long) englishTerms.length);
        assertEquals("stage=plamo-japanese-terms-size", JAPANESE_TERMS_SIZE,
                (long) japaneseTerms.length);
        assertEquals("stage=plamo-english-terms-sha256", ENGLISH_TERMS_SHA256,
                ModelPackageTest.digest(englishTerms));
        assertEquals("stage=plamo-japanese-terms-sha256", JAPANESE_TERMS_SHA256,
                ModelPackageTest.digest(japaneseTerms));
        String englishText = new String(englishTerms, StandardCharsets.UTF_8);
        String japaneseText = new String(japaneseTerms, StandardCharsets.UTF_8);

        AtomicInteger selections = new AtomicInteger();
        Instrumentation.ActivityMonitor monitor = new Instrumentation.ActivityMonitor() {
            @Override
            public Instrumentation.ActivityResult onStartActivity(Intent intent) {
                if (!Intent.ACTION_OPEN_DOCUMENT_TREE.equals(intent.getAction())) return null;
                assertTrue("stage=tree-read-grant",
                        (intent.getFlags() & Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0);
                assertEquals("stage=tree-not-persistable", 0,
                        intent.getFlags() & Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
                assertEquals("stage=tree-no-write-grant", 0,
                        intent.getFlags() & Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
                selections.incrementAndGet();
                intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI,
                        DocumentsContract.buildDocumentUri("com.android.externalstorage.documents",
                                "primary:Documents/" + FOLDER));
                return null;
            }
        };
        getInstrumentation().addMonitor(monitor);
        try {
            click("stage=import-local-plamo",
                    n -> named(n, IMPORT_LABEL) && n.isEnabled());
            reveal("stage=integrity-consent-title",
                    n -> named(n, INTEGRITY_TITLE)).recycle();
            click("stage=integrity-confirm",
                    n -> named(n, INTEGRITY_CONFIRM) && n.isEnabled());
            chooseFixture(selections);
            reveal("stage=terms-title", n -> named(n, TERMS_TITLE)).recycle();
            reveal("stage=terms-package-id", n -> named(n, PACKAGE_ID)).recycle();
            reveal("stage=terms-user-local-provenance",
                    n -> named(n, USER_LOCAL_PROVENANCE)).recycle();
            reveal("stage=terms-verified-count", n -> named(n, VERIFIED_TERMS)).recycle();
            reveal("stage=terms-model-digest",
                    n -> named(n, MODEL_DIGEST_LINE)).recycle();
            reveal("stage=terms-english-digest",
                    n -> named(n, ENGLISH_TERMS_DIGEST_LINE)).recycle();
            reveal("stage=terms-japanese-digest",
                    n -> named(n, JAPANESE_TERMS_DIGEST_LINE)).recycle();
            String englishPrefix = prefixOf(englishText);
            String japanesePrefix = prefixOf(japaneseText);
            reveal("stage=terms-english-text",
                    n -> startsWithText(n, englishPrefix)).recycle();
            reveal("stage=terms-japanese-text",
                    n -> startsWithText(n, japanesePrefix)).recycle();
            click("stage=accept-terms", n -> named(n, ACCEPT) && n.isEnabled());
            reveal("stage=session-active", n -> named(n, SESSION_ACTIVE)).recycle();

            // Explicit app-local copy: consent and a fresh SAF selection.
            click("stage=copy-open", n -> named(n, COPY) && n.isEnabled());
            reveal("stage=copy-consent-title",
                    n -> named(n, COPY_CONSENT_TITLE)).recycle();
            click("stage=copy-confirm", n -> named(n, COPY) && n.isEnabled());
            chooseFixture(selections);
            awaitLabel("stage=copy-success-not-seen", COPY_SUCCESS,
                    LONG_OPERATION_TIMEOUT_MILLIS);

            // Recheck the external folder separately from private-copy activation.
            click("stage=verify-open", n -> named(n, VERIFY) && n.isEnabled());
            reveal("stage=integrity-consent-title",
                    n -> named(n, INTEGRITY_TITLE)).recycle();
            click("stage=integrity-confirm",
                    n -> named(n, INTEGRITY_CONFIRM) && n.isEnabled());
            chooseFixture(selections);
            awaitLabel("stage=integrity-success-not-seen", INTEGRITY_SUCCESS,
                    LONG_OPERATION_TIMEOUT_MILLIS);
            reveal("stage=binding-active", n -> named(n, BINDING_ACTIVE)).recycle();
            // The ordinary entry point has no deployed prompt policy. The
            // configured workspace exercises the separate opt-in after restart.
            reveal("stage=runtime-unavailable",
                    n -> named(n, "On-device translation is unavailable.")).recycle();
            AccessibilityNodeInfo runtimeUse =
                    findInApplication(n -> named(n, RUNTIME_USE_ACTIVE) || named(n, RUNTIME_USE_ALLOW));
            if (runtimeUse != null) {
                runtimeUse.recycle();
                fail("stage=unexpected-runtime-permission");
            }
            assertEquals("stage=selection-count", 3, selections.get());
        } finally {
            getInstrumentation().removeMonitor(monitor);
        }
    }

    private void chooseFixture(AtomicInteger selections) {
        int expectedSelection = selections.get() + 1;
        clickPickerButton("Use this folder", FOLDER, "picker-folder", selections,
                expectedSelection);
        clickPickerButton("Allow", "Allow Kotoha to access files in " + FOLDER + "?",
                "picker-confirm", selections, expectedSelection);
    }

    // Only act in the English AOSP picker, with the fixture identity and
    // button visible in the same active window. Never accept a fallback root.
    // Fail with fixed stages only; never emit picker labels or document names.
    private void clickPickerButton(String label, String expectedTitle, String stage,
            AtomicInteger selections, int expectedSelection) {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        boolean sawPickerWindow = false;
        boolean sawExpectedTitle = false;
        do {
            AccessibilityNodeInfo root = activeDocumentsUiRoot();
            if (root != null) {
                try {
                    sawPickerWindow = true;
                    AccessibilityNodeInfo title = find(AccessibilityNodeInfo.obtain(root),
                            n -> n.isVisibleToUser() && named(n, expectedTitle));
                    if (title != null) {
                        try {
                            sawExpectedTitle = true;
                        } finally {
                            title.recycle();
                        }
                        AccessibilityNodeInfo button = find(AccessibilityNodeInfo.obtain(root),
                                n -> n.isVisibleToUser() && n.isEnabled() && n.isClickable()
                                        && label.equalsIgnoreCase(string(n.getText())));
                        if (button != null) {
                            try {
                                if (button.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return;
                                fail("stage=" + stage + "-action");
                            } finally {
                                button.recycle();
                            }
                        }
                    }
                } finally {
                    root.recycle();
                }
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        if (!sawPickerWindow) {
            if (selections.get() < expectedSelection) fail("stage=" + stage + "-launch");
            fail("stage=" + stage + "-window");
        }
        if (!sawExpectedTitle) fail("stage=" + stage + "-target");
        fail("stage=" + stage + "-button");
    }

    private AccessibilityNodeInfo activeDocumentsUiRoot() {
        List<AccessibilityWindowInfo> windows = automation.getWindows();
        try {
            for (AccessibilityWindowInfo window : windows) {
                if (window.getType() != AccessibilityWindowInfo.TYPE_APPLICATION || !window.isActive()) {
                    continue;
                }
                AccessibilityNodeInfo root = window.getRoot();
                if (root == null) continue;
                if ("com.android.documentsui".contentEquals(string(root.getPackageName()))) {
                    return root;
                }
                root.recycle();
            }
            return null;
        } finally {
            for (AccessibilityWindowInfo window : windows) window.recycle();
        }
    }

    private void awaitLabel(String stage, String label, long waitMillis) {
        long deadline = SystemClock.uptimeMillis() + waitMillis;
        do {
            AccessibilityNodeInfo node = findInApplication(n -> named(n, label));
            if (node != null) {
                node.recycle();
                return;
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail(stage);
    }

    private static String prefixOf(String text) {
        int end = Math.min(200, text.length());
        while (end > 0 && Character.isHighSurrogate(text.charAt(end - 1))) end--;
        return text.substring(0, end);
    }

    private static boolean startsWithText(AccessibilityNodeInfo node, String prefix) {
        return string(node.getText()).startsWith(prefix)
                || string(node.getContentDescription()).startsWith(prefix);
    }
}
