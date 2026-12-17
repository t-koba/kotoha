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
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;
import java.util.List;
import java.util.concurrent.TimeoutException;
import java.util.function.Predicate;

/** Shared accessibility and keyboard mechanics for the production workspace. */
@SuppressWarnings("deprecation")
abstract class MainActivityTestBase extends ActivityInstrumentationTestCase2<MainActivity> {
    private final boolean stageDiagnostics;
    UiAutomation automation;
    private String appPackageName;
    long timeoutMillis;
    long pollMillis;

    MainActivityTestBase(boolean stageDiagnostics) {
        super(MainActivity.class);
        this.stageDiagnostics = stageDiagnostics;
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
        click(stageDiagnostics ? "stage=setup-language-menu" : "interface language menu",
                n -> named(n, "Interface language") || named(n, "表示言語"));
        click(stageDiagnostics ? "stage=setup-english" : "English", n -> named(n, "English"));
        // Disabled until production startup has finished reading the encrypted draft.
        reveal(stageDiagnostics ? "stage=setup-save-available" : "save available",
                MainActivityTestBase::canSave).recycle();
    }

    static boolean canSave(AccessibilityNodeInfo node) {
        return named(node, "Save workspace") && node.isEnabled();
    }

    private String editFailure(String id, String reason) {
        return (stageDiagnostics ? "stage=edit-" + id : id + " edit") + "-" + reason;
    }

    void setField(String id, String value) throws TimeoutException {
        setField(id, null, value);
    }

    void setField(String id, String current, String value) throws TimeoutException {
        // Instrumentation key injection occasionally drops an entire entry
        // under emulator load: the editor is focused yet still empty after
        // typing. That one signature (empty edit) is retried; every
        // other failure (click, focus, wrong text) fails on first attempt.
        for (int attempt = 0; ; attempt++) {
            try {
                setFieldOnce(id, current, value);
                return;
            } catch (AssertionError error) {
                String message = String.valueOf(error.getMessage());
                boolean droppedEntry = message.equals(editFailure(id, "empty"));
                if (!droppedEntry || attempt >= 2) throw error;
            }
        }
    }

    private void setFieldOnce(String id, String current, String value) throws TimeoutException {
        // A populated manual field may no longer carry its identifier on the
        // editable node; its known current synthetic text identifies it instead.
        Predicate<AccessibilityNodeInfo> target = n -> field(n, id)
                || (current != null && n.isEditable() && current.equals(string(n.getText())));
        click(stageDiagnostics ? "stage=set-" + id : id, target);
        typeIntoFocusedEditor(stageDiagnostics ? "stage=focus-" + id : id + " focus",
                target, value, "edit-" + id + "-idle-timeout");
        awaitEdit(id, value);
    }

    final void typeIntoFocusedEditor(String focusDescription, Predicate<AccessibilityNodeInfo> target,
            String value, String idleStage) throws TimeoutException {
        // Let Flutter bring the focused editor into view. Scrolling while waiting
        // for focus or an edit can move it off screen before semantics update.
        AccessibilityNodeInfo editor = awaitVisible(focusDescription,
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
            awaitIdle(idleStage);
        }
    }

    void awaitIdle(String stage) throws TimeoutException {
        automation.waitForIdle(250, timeoutMillis);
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
        if (poll.exactWithoutId) fail(editFailure(id, "noid"));
        if (poll.lastLength == 0) fail(editFailure(id, "empty"));
        if (poll.lastLength > 0) fail(editFailure(id, "other"));

        // Flutter may omit the editor entirely until scrolled back into view.
        AccessibilityNodeInfo match = findVisible(
                n -> fieldWithValue(n, id, value), true);
        if (match == null) fail(editFailure(id, "absent"));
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

    void assertField(String id, String value) {
        reveal(stageDiagnostics ? "stage=assert-" + id : id,
                n -> fieldWithValue(n, id, value)).recycle();
    }

    static boolean fieldWithValue(AccessibilityNodeInfo node, String id, String value) {
        // The exact value must sit in the editable node bound to this field's
        // identifier (itself, its container, or its unique label), so values
        // swapped between cards still fail.
        return field(node, id) && value.equals(string(node.getText()));
    }

    void click(String description, Predicate<AccessibilityNodeInfo> predicate) {
        AccessibilityNodeInfo node = reveal(description, predicate);
        try {
            assertTrue(description, node.performAction(AccessibilityNodeInfo.ACTION_CLICK));
        } finally {
            node.recycle();
        }
    }

    AccessibilityNodeInfo reveal(String description,
            Predicate<AccessibilityNodeInfo> predicate) {
        return awaitVisible(description, predicate, true);
    }

    private AccessibilityNodeInfo awaitVisible(String description,
            Predicate<AccessibilityNodeInfo> predicate, boolean allowScroll) {
        // findVisible polls until its deadline. Keep a stage= description at
        // the message start so the instrumentation summary can report it.
        AccessibilityNodeInfo node = findVisible(predicate, allowScroll);
        if (node == null) {
            fail(description.startsWith("stage=")
                    ? description
                    : "Visible accessibility state unavailable: " + description);
        }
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
                boolean scrolled;
                try {
                    scrolled = performScroll(scroll, direction);
                } finally {
                    scroll.recycle();
                }
                if (scrolled) continue;
                if (direction == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD) {
                    direction = AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD;
                } else {
                    scrollExhausted = true;
                }
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        return null;
    }

    private boolean performScroll(AccessibilityNodeInfo scroll, int direction) {
        if ((scroll.getActions() & direction) == 0) return false;
        // Wait for Flutter's scroll event so the next search reads the updated
        // semantics tree instead of issuing a second scroll past the target.
        final boolean[] accepted = {false};
        try {
            automation.executeAndWaitForEvent(
                    () -> accepted[0] = scroll.performAction(direction),
                    event -> event.getEventType() == AccessibilityEvent.TYPE_VIEW_SCROLLED
                            && appPackageName.contentEquals(string(event.getPackageName())),
                    Math.min(timeoutMillis, 2000L));
        } catch (TimeoutException ignored) {
            return false;
        }
        return accepted[0];
    }

    AccessibilityNodeInfo findInApplication(Predicate<AccessibilityNodeInfo> predicate) {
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

    static boolean field(AccessibilityNodeInfo node, String id) {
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

    static boolean named(AccessibilityNodeInfo node, String label) {
        return label.equals(string(node.getContentDescription()))
                || label.equals(string(node.getText()))
                || label.equals(string(node.getTooltipText()));
    }

    static String string(CharSequence value) {
        return value == null ? "" : value.toString();
    }
}
