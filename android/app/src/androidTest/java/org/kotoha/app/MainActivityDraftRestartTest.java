package org.kotoha.app;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.UiAutomation;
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
        setField("source-text", SOURCE_INITIAL, SOURCE_FINAL);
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
        AccessibilityNodeInfo node = findInApplication(
                n -> fieldWithValue(n, id, value) && n.isVisibleToUser());
        assertNotNull(id, node);
        try {
            assertTrue(id, value.equals(string(node.getText())));
        } finally {
            node.recycle();
        }
    }

    private void setField(String id, String value) throws TimeoutException {
        setField(id, null, value);
    }

    private void setField(String id, String current, String value) throws TimeoutException {
        // Instrumentation key injection occasionally drops an entire entry
        // under emulator load: the editor is focused yet still empty after
        // typing. That one signature (<id> edit-empty) is retried; every
        // other failure (click, focus, wrong text) fails on first attempt.
        for (int attempt = 0; ; attempt++) {
            try {
                setFieldOnce(id, current, value);
                return;
            } catch (AssertionError error) {
                String message = String.valueOf(error.getMessage());
                boolean droppedEntry = message.equals(id + " edit-empty");
                if (!droppedEntry || attempt >= 2) throw error;
            }
        }
    }

    private void setFieldOnce(String id, String current, String value) throws TimeoutException {
        // A populated manual field may no longer carry its identifier on the
        // editable node; its known current synthetic text identifies it instead.
        Predicate<AccessibilityNodeInfo> target = n -> field(n, id)
                || (current != null && n.isEditable() && current.equals(string(n.getText())));
        click(id, target);
        // Let Flutter bring the focused editor into view. Scrolling while waiting
        // for focus or an edit can move it off screen before semantics update.
        AccessibilityNodeInfo editor = awaitVisible(id + " focus",
                n -> target.test(n) && n.isFocused(), false);
        try {
            if (Build.VERSION.SDK_INT >= 30) awaitIme();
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
        // The synthetic values use only ASCII letters and spaces.
        getInstrumentation().sendStringSync(value);

        // Restore the adjustResize viewport before checking the typed text.
        // Target only the IME: Back could close the activity on a hardware keyboard.
        if (Build.VERSION.SDK_INT >= 30) {
            getInstrumentation().runOnMainSync(() -> {
                Window window = getActivity().getWindow();
                if (imeVisible(window)) {
                    window.getInsetsController().hide(WindowInsets.Type.ime());
                }
            });
            automation.waitForIdle(250, timeoutMillis);
        }
        awaitEdit(id, value);
    }

    private static boolean imeVisible(Window window) {
        WindowInsets insets = window.getDecorView().getRootWindowInsets();
        return insets != null && insets.isVisible(WindowInsets.Type.ime());
    }

    private void awaitIme() {
        // A hardware keyboard may leave the IME hidden throughout the edit.
        long deadline = SystemClock.uptimeMillis() + Math.min(2000L, timeoutMillis);
        boolean[] visible = new boolean[1];
        do {
            getInstrumentation().runOnMainSync(() ->
                    visible[0] = imeVisible(getActivity().getWindow()));
            long remaining = deadline - SystemClock.uptimeMillis();
            if (visible[0] || remaining <= 0) return;
            SystemClock.sleep(Math.min(pollMillis, remaining));
        } while (SystemClock.uptimeMillis() < deadline);
    }

    private void awaitEdit(String id, String value) {
        // Flutter may expose the identifier separately from the focused editor.
        class EditPoll implements Predicate<AccessibilityNodeInfo> {
            int lastLength = -1;
            boolean exactWithoutId;

            @Override
            public boolean test(AccessibilityNodeInfo node) {
                boolean identified = id.equals(node.getViewIdResourceName());
                if (identified) lastLength = string(node.getText()).length();
                if (!node.isEditable() || !value.equals(string(node.getText()))) return false;
                if (!identified) exactWithoutId = true;
                return identified || node.isFocused();
            }
        }
        EditPoll poll = new EditPoll();
        // A clipped editor can expose its text even when not marked visible.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            AccessibilityNodeInfo node = findInApplication(poll);
            if (node != null) {
                node.recycle();
                return;
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        if (poll.exactWithoutId) fail(id + " edit-noid");
        if (poll.lastLength == 0) fail(id + " edit-empty");
        if (poll.lastLength > 0) fail(id + " edit-other");

        // Flutter may omit the editor entirely until scrolled back into view.
        AccessibilityNodeInfo match = findVisible(
                n -> fieldWithValue(n, id, value), true);
        if (match == null) fail(id + " edit-absent");
        match.recycle();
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
        reveal(id, n -> fieldWithValue(n, id, value)).recycle();
    }

    private static boolean fieldWithValue(AccessibilityNodeInfo node, String id, String value) {
        // The exact value must sit in the editable node bound to this field's
        // identifier (itself, its container, or its unique label), so values
        // swapped between cards still fail.
        return field(node, id) && value.equals(string(node.getText()));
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
        AccessibilityNodeInfo node = findVisible(predicate, allowScroll);
        if (node == null) fail("Visible accessibility state unavailable: " + description);
        return node;
    }

    private AccessibilityNodeInfo findVisible(Predicate<AccessibilityNodeInfo> predicate,
            boolean allowScroll) {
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

    private static boolean ancestorCarriesId(AccessibilityNodeInfo node, String id) {
        AccessibilityNodeInfo parent = node.getParent();
        while (parent != null) {
            boolean carries = id.equals(parent.getViewIdResourceName());
            AccessibilityNodeInfo next = parent.getParent();
            parent.recycle();
            if (carries) {
                if (next != null) next.recycle();
                return true;
            }
            parent = next;
        }
        return false;
    }

    private static boolean subtreeCarriesId(AccessibilityNodeInfo node, String id) {
        for (int i = 0; i < node.getChildCount(); i++) {
            AccessibilityNodeInfo child = node.getChild(i);
            boolean carries = child != null
                    && (id.equals(child.getViewIdResourceName()) || subtreeCarriesId(child, id));
            if (child != null) child.recycle();
            if (carries) return true;
        }
        return false;
    }

    private static boolean field(AccessibilityNodeInfo node, String id) {
        if (!node.isEditable()) return false;
        if (id.equals(node.getViewIdResourceName())) return true;
        if (ancestorCarriesId(node, id) || subtreeCarriesId(node, id)) return true;
        // Once a manual field is non-empty, its attributed-value Semantics may
        // expose the identifier separately from the editable node. The manual
        // fields have unique English labels (setUp forces English), unlike the
        // target-language fields, whose labels repeat and which keep their ids.
        String label = switch (id) {
            case "source-text" -> "Source text";
            case "translation-text-0" -> "Manual translation 1";
            case "translation-text-1" -> "Manual translation 2";
            default -> null;
        };
        return label != null && named(node, label);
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
