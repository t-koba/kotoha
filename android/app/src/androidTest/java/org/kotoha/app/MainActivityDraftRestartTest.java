package org.kotoha.app;

import android.os.SystemClock;
import android.view.accessibility.AccessibilityNodeInfo;
import java.util.concurrent.TimeoutException;

/** Separate connected runs on one emulator; only the host stops the app between them. */
@SuppressWarnings("deprecation") // Android SDK test APIs; no third-party test dependencies.
public final class MainActivityDraftRestartTest extends MainActivityTestBase {
    // Fixed synthetic workspace. Values stay in memory and on the ephemeral
    // emulator only; diagnostics never emit them.
    private static final String SOURCE_LANGUAGE = "en";
    private static final String SOURCE_INITIAL = "restart probe source";
    private static final String SOURCE_FINAL = "restart probe source revised";
    private static final String TARGET_LANGUAGE_0 = "fr";
    private static final String TRANSLATION_0 = "restart probe first translation";
    private static final String TARGET_LANGUAGE_1 = "de";
    private static final String TRANSLATION_1 = "restart probe second translation";

    public MainActivityDraftRestartTest() {
        super(/* stageDiagnostics= */ false);
    }

    public void testSaveEncryptedDraft() throws TimeoutException {
        setField("source-language", SOURCE_LANGUAGE);
        setField("source-text", SOURCE_INITIAL);
        setField("target-language-0", TARGET_LANGUAGE_0);
        setField("translation-text-0", TRANSLATION_0);
        // Only the first translation predates this source revision.
        setField("source-text", SOURCE_INITIAL, SOURCE_FINAL);
        click("add translation", n -> named(n, "Add translation"));
        // The second card is added below the fold of a long workspace list.
        // Reveal the add button after it so both of its fields are on screen
        // before editing them; Flutter omits off-screen semantics.
        reveal("end of cards", n -> named(n, "Add translation")).recycle();
        automation.waitForIdle(250, timeoutMillis);
        setField("target-language-1", TARGET_LANGUAGE_1);
        setField("translation-text-1", TRANSLATION_1);
        assertWorkspace();
        click("save workspace", MainActivityDraftRestartTest::canSave);
        // The outcome notice is shown for only a few seconds, so poll in
        // place instead of reveal(): scrolling away from Save can miss the
        // whole window before the search comes back. The header item stays
        // in the tree at this scroll position, visible or not.
        AccessibilityNodeInfo saveNotice = null;
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            saveNotice = findInApplication(n ->
                    named(n, "Workspace saved.") || named(n, "Could not save the workspace."));
            if (saveNotice != null) break;
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        if (saveNotice == null) {
            fail("Visible accessibility state unavailable: save result");
        }
        try {
            assertTrue("save failure notice", named(saveNotice, "Workspace saved."));
        } finally {
            saveNotice.recycle();
        }
    }

    public void testRestoreEncryptedDraft() throws TimeoutException {
        assertWorkspace();
    }

    private void assertWorkspace() throws TimeoutException {
        assertField("source-language", SOURCE_LANGUAGE);
        assertField("source-text", SOURCE_FINAL);
        assertField("target-language-0", TARGET_LANGUAGE_0);
        reveal("first review flag", n -> named(n, "Translation 1 needs review")).recycle();
        assertField("translation-text-0", TRANSLATION_0);
        // Flutter omits off-screen semantics. Require both fields bracketing
        // the second card's review row in view before asserting its absence.
        reveal("end of cards", n -> named(n, "Add translation")).recycle();
        automation.waitForIdle(250, timeoutMillis);
        assertVisibleField("target-language-1", TARGET_LANGUAGE_1);
        assertVisibleField("translation-text-1", TRANSLATION_1);
        assertTrue("unexpected second review flag", findInApplication(
                n -> named(n, "Translation 2 needs review")) == null);
    }

    private void assertVisibleField(String id, String value) {
        AccessibilityNodeInfo node = findInApplication(
                n -> fieldWithValue(n, id, value) && n.isVisibleToUser());
        assertNotNull(id, node);
        try {
            assertTrue(id, value.equals(string(node.getText())));
        } finally {
            node.recycle();
        }
    }
}
