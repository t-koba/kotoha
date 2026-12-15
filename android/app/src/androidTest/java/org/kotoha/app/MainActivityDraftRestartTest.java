package org.kotoha.app;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.UiAutomation;
import android.os.Bundle;
import android.os.SystemClock;
import android.test.ActivityInstrumentationTestCase2;
import android.test.InstrumentationTestRunner;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;
import java.util.List;
import java.util.concurrent.TimeoutException;
import java.util.function.Predicate;

/** Separate connected runs on one emulator; only the host stops the app between them. */
@SuppressWarnings("deprecation") // Android SDK test APIs; no third-party test dependencies.
public final class MainActivityDraftRestartTest
        extends ActivityInstrumentationTestCase2<MainActivity> {
    // Fixed synthetic workspace. Values stay in memory and on the ephemeral
    // emulator only; diagnostics never emit them.
    private static final String SOURCE_LANGUAGE = "en";
    private static final String SOURCE_INITIAL = "restart probe source";
    private static final String SOURCE_FINAL = "restart probe source revised";
    private static final String TARGET_LANGUAGE_0 = "fr";
    private static final String TRANSLATION_0 = "restart probe first translation";
    private static final String TARGET_LANGUAGE_1 = "de";
    private static final String TRANSLATION_1 = "restart probe second translation";

    private UiAutomation automation;
    private String appPackageName;
    private long timeoutMillis;
    private long pollMillis;

    public MainActivityDraftRestartTest() {
        super(MainActivity.class);
    }

    @Override
    protected void setUp() throws Exception {
        super.setUp();
        Bundle args = ((InstrumentationTestRunner) getInstrumentation()).getArguments();
        timeoutMillis = Long.parseLong(args.getString("axTimeoutMillis", "10000"));
        pollMillis = Long.parseLong(args.getString("axPollMillis", "100"));
        assertTrue(timeoutMillis > 0 && pollMillis > 0);
        appPackageName = getInstrumentation().getTargetContext().getPackageName();
        automation = getInstrumentation().getUiAutomation();
        assertNotNull("UiAutomation must be available", automation);
        AccessibilityServiceInfo service = automation.getServiceInfo();
        service.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
                | AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS;
        automation.setServiceInfo(service);

        assertNotNull("Production activity must launch", getActivity());
        click("interface language menu", n -> named(n, "Interface language")
                || named(n, "表示言語"));
        click("English", n -> named(n, "English"));
        // Disabled until production startup has finished reading the encrypted draft.
        reveal("save available", MainActivityDraftRestartTest::canSave).recycle();
    }

    public void testSaveEncryptedDraft() throws TimeoutException {
        setField("source-language", SOURCE_LANGUAGE);
        setField("source-text", SOURCE_INITIAL);
        setField("target-language-0", TARGET_LANGUAGE_0);
        setField("translation-text-0", TRANSLATION_0);
        // Only the first translation predates this source revision.
        setField("source-text", SOURCE_FINAL);
        click("add translation", n -> named(n, "Add translation"));
        setField("target-language-1", TARGET_LANGUAGE_1);
        setField("translation-text-1", TRANSLATION_1);
        assertWorkspace();
        click("save workspace", MainActivityDraftRestartTest::canSave);
        reveal("save completed", n -> named(n, "Workspace saved.")).recycle();
    }

    public void testRestoreEncryptedDraft() throws TimeoutException {
        assertWorkspace();
    }

    private static boolean canSave(AccessibilityNodeInfo node) {
        return named(node, "Save workspace") && node.isEnabled();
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
        AccessibilityNodeInfo node = findInApplication(n -> field(n, id) && n.isVisibleToUser());
        assertNotNull(id, node);
        try {
            assertTrue(id, value.equals(string(node.getText())));
        } finally {
            node.recycle();
        }
    }

    private void setField(String id, String value) {
        AccessibilityNodeInfo node = reveal(id, n -> field(n, id));
        Bundle args = new Bundle();
        args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value);
        try {
            assertTrue(id, node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args));
        } finally {
            node.recycle();
        }
        assertField(id, value);
    }

    private void assertField(String id, String value) {
        reveal(id, n -> field(n, id) && value.equals(string(n.getText()))).recycle();
    }

    private void click(String description, Predicate<AccessibilityNodeInfo> predicate) {
        AccessibilityNodeInfo node = reveal(description, predicate);
        try {
            assertTrue(description, node.performAction(AccessibilityNodeInfo.ACTION_CLICK));
        } finally {
            node.recycle();
        }
    }

    private AccessibilityNodeInfo reveal(String description,
            Predicate<AccessibilityNodeInfo> predicate) {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        int direction = AccessibilityNodeInfo.ACTION_SCROLL_FORWARD;
        do {
            AccessibilityNodeInfo node = findInApplication(
                    n -> n.isVisibleToUser() && predicate.test(n));
            if (node != null) return node;
            AccessibilityNodeInfo scroll = findInApplication(
                    n -> n.isScrollable() && !n.isEditable());
            if (scroll != null) {
                try {
                    if ((scroll.getActions() & direction) == 0) {
                        direction = direction == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
                                ? AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
                                : AccessibilityNodeInfo.ACTION_SCROLL_FORWARD;
                    }
                    scroll.performAction(direction);
                } finally {
                    scroll.recycle();
                }
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail("Visible accessibility state unavailable: " + description);
        return null;
    }

    private AccessibilityNodeInfo findInApplication(Predicate<AccessibilityNodeInfo> predicate) {
        List<AccessibilityWindowInfo> windows = automation.getWindows();
        try {
            for (AccessibilityWindowInfo window : windows) {
                if (window.getType() != AccessibilityWindowInfo.TYPE_APPLICATION) continue;
                AccessibilityNodeInfo node = find(window.getRoot(), n ->
                        appPackageName.contentEquals(string(n.getPackageName()))
                                && predicate.test(n));
                if (node != null) return node;
            }
            return null;
        } finally {
            for (AccessibilityWindowInfo window : windows) window.recycle();
        }
    }

    private static AccessibilityNodeInfo find(AccessibilityNodeInfo node,
            Predicate<AccessibilityNodeInfo> predicate) {
        if (node == null) return null;
        try {
            if (predicate.test(node)) return AccessibilityNodeInfo.obtain(node);
            for (int i = 0; i < node.getChildCount(); i++) {
                AccessibilityNodeInfo found = find(node.getChild(i), predicate);
                if (found != null) return found;
            }
            return null;
        } finally {
            node.recycle();
        }
    }

    private static boolean field(AccessibilityNodeInfo node, String id) {
        return node.isEditable() && id.equals(node.getViewIdResourceName());
    }

    private static boolean named(AccessibilityNodeInfo node, String label) {
        return label.equals(string(node.getContentDescription()))
                || label.equals(string(node.getText()))
                || label.equals(string(node.getTooltipText()));
    }

    private static String string(CharSequence value) {
        return value == null ? "" : value.toString();
    }
}
