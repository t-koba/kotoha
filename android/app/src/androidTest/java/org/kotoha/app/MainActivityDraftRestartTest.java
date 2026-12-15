package org.kotoha.app;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.UiAutomation;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.test.ActivityInstrumentationTestCase2;
import android.test.InstrumentationTestRunner;
import android.view.KeyEvent;
import android.view.Window;
import android.view.WindowInsets;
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
    private ClipboardManager clipboard;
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
        clipboard = getActivity().getSystemService(ClipboardManager.class);
        assertNotNull("Clipboard must be available", clipboard);
        click("interface language menu", n -> named(n, "Interface language")
                || named(n, "表示言語"));
        click("English", n -> named(n, "English"));
        // Disabled until production startup has finished reading the encrypted draft.
        reveal("save available", MainActivityDraftRestartTest::canSave).recycle();
    }

    @Override
    protected void tearDown() throws Exception {
        try {
            // Only synthetic test input is placed on the clipboard.
            if (clipboard != null) {
                getInstrumentation().runOnMainSync(() -> clipboard.clearPrimaryClip());
            }
        } finally {
            super.tearDown();
        }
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

    private void setField(String id, String value) throws TimeoutException {
        click(id, n -> field(n, id));
        // Let Flutter bring the focused editor into view. Scrolling while waiting
        // for focus or an edit can move it off screen before semantics update.
        AccessibilityNodeInfo editor = awaitVisible(id + " focus",
                n -> field(n, id) && n.isFocused(), false);
        try {
            int length = string(editor.getText()).length();
            if (length > 0) {
                Bundle selection = new Bundle();
                selection.putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, 0);
                selection.putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, length);
                if (!editor.getActionList().contains(
                        AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_SELECTION)
                        || !editor.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, selection)) {
                    controlKey(KeyEvent.KEYCODE_A);
                }
            }
        } finally {
            editor.recycle();
        }
        // Paste exercises the focused editor without a Unicode key-map dependency.
        setClipboardText(value);
        controlKey(KeyEvent.KEYCODE_V);

        // Restore the adjustResize viewport before checking the pasted text.
        // Target only the IME: Back could close the activity on a hardware keyboard.
        if (Build.VERSION.SDK_INT >= 30) {
            getInstrumentation().runOnMainSync(() -> {
                Window window = getActivity().getWindow();
                WindowInsets insets = window.getDecorView().getRootWindowInsets();
                if (insets != null && insets.isVisible(WindowInsets.Type.ime())) {
                    window.getInsetsController().hide(WindowInsets.Type.ime());
                }
            });
            automation.waitForIdle(250, timeoutMillis);
        }
        awaitEdit(id, value);
    }

    private void awaitEdit(String id, String value) {
        Predicate<AccessibilityNodeInfo> edited =
                n -> field(n, id) && value.equals(string(n.getText()));
        // A clipped editor can expose its text even when not marked visible.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            AccessibilityNodeInfo node = findInApplication(edited);
            if (node != null) {
                node.recycle();
                return;
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        // Flutter may omit the editor entirely until scrolled back into view.
        reveal(id + " edit", edited).recycle();
    }

    private void setClipboardText(String value) {
        getInstrumentation().runOnMainSync(() ->
                clipboard.setPrimaryClip(ClipData.newPlainText("draft restart", value)));
    }

    private void controlKey(int keyCode) {
        long now = SystemClock.uptimeMillis();
        int meta = KeyEvent.META_CTRL_ON | KeyEvent.META_CTRL_LEFT_ON;
        getInstrumentation().sendKeySync(
                new KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_CTRL_LEFT, 0, meta));
        try {
            pressKey(keyCode, meta);
        } finally {
            getInstrumentation().sendKeySync(new KeyEvent(now, SystemClock.uptimeMillis(),
                    KeyEvent.ACTION_UP, KeyEvent.KEYCODE_CTRL_LEFT, 0, 0));
        }
    }

    private void pressKey(int keyCode, int meta) {
        long downTime = SystemClock.uptimeMillis();
        getInstrumentation().sendKeySync(
                new KeyEvent(downTime, downTime, KeyEvent.ACTION_DOWN, keyCode, 0, meta));
        getInstrumentation().sendKeySync(new KeyEvent(downTime, SystemClock.uptimeMillis(),
                KeyEvent.ACTION_UP, keyCode, 0, meta));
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
        return awaitVisible(description, predicate, true);
    }

    private AccessibilityNodeInfo awaitVisible(String description,
            Predicate<AccessibilityNodeInfo> predicate, boolean allowScroll) {
        // Flutter's Android bridge omits hidden children, so an absent field cannot
        // be addressed with ACTION_SHOW_ON_SCREEN. setUp leaves the list scrolled
        // to Save, so search back once forward scrolling stops being accepted.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        int direction = AccessibilityNodeInfo.ACTION_SCROLL_FORWARD;
        boolean scrollExhausted = !allowScroll;
        do {
            AccessibilityNodeInfo node = findInApplication(
                    n -> n.isVisibleToUser() && predicate.test(n));
            if (node != null) return node;
            AccessibilityNodeInfo scroll = scrollExhausted ? null : findInApplication(
                    n -> n.isScrollable() && !n.isEditable());
            if (scroll != null) {
                try {
                    if ((scroll.getActions() & direction) == 0
                            || !scroll.performAction(direction)) {
                        if (direction == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD) {
                            direction = AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD;
                        } else {
                            scrollExhausted = true;
                        }
                    }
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
