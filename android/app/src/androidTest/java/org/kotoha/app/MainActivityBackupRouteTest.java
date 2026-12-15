package org.kotoha.app;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Intent;
import android.net.Uri;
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
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Predicate;

/** Synthetic backup bytes on the emulator; ActivityMonitor stands in for DocumentsUI. */
@SuppressWarnings("deprecation") // Android SDK test APIs; no third-party test dependencies.
public final class MainActivityBackupRouteTest
        extends ActivityInstrumentationTestCase2<MainActivity> {
    // Fixed synthetic workspace. Values stay in memory and on the ephemeral
    // emulator only; diagnostics never emit them.
    private static final String SOURCE_LANGUAGE = "en";
    private static final String TARGET_LANGUAGE = "fr";
    private static final String SOURCE = "backup route source";
    private static final String FLAGGED_SOURCE = "backup route flagged source";
    private static final String DIVERGED_TRANSLATION = "backup route translation diverged";
    private static final String TRANSLATION = "backup route translation";
    private static final String PASSPHRASE = "backup-route-passphrase-1";
    private static final String WRONG_PASSPHRASE = "backup-route-wrong-passphrase";
    private static final Uri BACKUP_URI =
            Uri.parse("content://org.kotoha.app.test.documents/backup");
    private static final byte[] MAGIC = "KOTOHA-BACKUP".getBytes(StandardCharsets.UTF_8);
    private static final String EXPORTED_NOTICE = "Encrypted backup exported.";
    private static final String RESTORE_FAILURE_NOTICE = "Could not restore the encrypted backup.";
    private static final String RESTORED_NOTICE = "Encrypted backup restored.";

    private UiAutomation automation;
    private String appPackageName;
    private long timeoutMillis;
    private long pollMillis;

    public MainActivityBackupRouteTest() {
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
        click("stage=setup-language-menu", n -> named(n, "Interface language")
                || named(n, "表示言語"));
        click("stage=setup-english", n -> named(n, "English"));
        // Disabled until production startup has finished reading the encrypted draft.
        reveal("stage=setup-save-available", MainActivityBackupRouteTest::canSave).recycle();
    }

    public void testBackupExportRestoreRoundTrip() throws TimeoutException {
        ImportTestProvider.clearCapturedBackup(getInstrumentation().getTargetContext());
        AtomicBoolean createSeen = new AtomicBoolean();
        AtomicBoolean openSeen = new AtomicBoolean();
        Instrumentation.ActivityMonitor monitor = backupMonitor(createSeen, openSeen);
        try {
            setField("source-language", SOURCE_LANGUAGE);
            setField("source-text", SOURCE);
            setField("target-language-0", TARGET_LANGUAGE);
            setField("translation-text-0", TRANSLATION);
            // Editing the source after the translation makes it stale:
            // the exported snapshot carries a nondefault review flag.
            setField("source-text", SOURCE, FLAGGED_SOURCE);
            reveal("stage=setup-flag-not-shown",
                    n -> named(n, "Translation 1 needs review")).recycle();

            click("stage=export-tap", n -> named(n, "Export encrypted backup"));
            setPassphraseField(PASSPHRASE);
            click("stage=export-passphrase-confirm", n -> named(n, "Continue"));
            awaitMonitor("stage=export-create-not-seen", createSeen);
            awaitBackupBytes();

            // Diverge the workspace so the restore has something to replace.
            // Editing the translation text alone does not clear its review
            // flag (the baseline generation is unchanged); marking it
            // reviewed does, so the pre-restore flag differs from the
            // exported snapshot.
            setField("translation-text-0", TRANSLATION, DIVERGED_TRANSLATION);
            reveal("end of cards", n -> named(n, "Add translation")).recycle();
            click("stage=restore-mark-reviewed", n -> named(n, "Mark reviewed"));
            awaitAbsent("stage=restore-flag-absent-before-restore",
                    n -> named(n, "Translation 1 needs review"));

            click("stage=restore-wrong-tap", n -> named(n, "Restore encrypted backup"));
            setPassphraseField(WRONG_PASSPHRASE);
            click("stage=restore-wrong-confirm", n -> named(n, "Continue"));
            awaitNotice("stage=restore-failure-not-seen", RESTORE_FAILURE_NOTICE);
            assertTrue("stage=restore-open-not-seen", openSeen.get());
            // A rejected restore leaves the workspace untouched, flag included.
            assertField("translation-text-0", DIVERGED_TRANSLATION);
            awaitAbsent("stage=restore-flag-absent-before-restore",
                    n -> named(n, "Translation 1 needs review"));

            click("stage=restore-tap", n -> named(n, "Restore encrypted backup"));
            setPassphraseField(PASSPHRASE);
            click("stage=restore-confirm", n -> named(n, "Continue"));
            confirmReplaceIfShown();
            awaitNotice("stage=restore-notice-not-seen", RESTORED_NOTICE);
            assertField("source-text", FLAGGED_SOURCE);
            assertField("translation-text-0", TRANSLATION);
            reveal("stage=restore-flag-not-restored",
                    n -> named(n, "Translation 1 needs review")).recycle();
        } finally {
            getInstrumentation().removeMonitor(monitor);
        }
    }

    private Instrumentation.ActivityMonitor backupMonitor(
            AtomicBoolean createSeen, AtomicBoolean openSeen) {
        Instrumentation.ActivityMonitor monitor = new Instrumentation.ActivityMonitor() {
            @Override public Instrumentation.ActivityResult onStartActivity(Intent intent) {
                if (Intent.ACTION_CREATE_DOCUMENT.equals(intent.getAction())) {
                    assertTrue("stage=export-create-category",
                            intent.hasCategory(Intent.CATEGORY_OPENABLE));
                    assertEquals("stage=export-create-type",
                            "application/octet-stream", intent.getType());
                    assertEquals("stage=export-create-title",
                            "workspace.kotoha-backup",
                            intent.getStringExtra(Intent.EXTRA_TITLE));
                    assertTrue("stage=export-create-grant", (intent.getFlags()
                            & Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != 0);
                    createSeen.set(true);
                    return new Instrumentation.ActivityResult(Activity.RESULT_OK,
                            new Intent().setData(BACKUP_URI)
                                    .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION));
                }
                if (Intent.ACTION_OPEN_DOCUMENT.equals(intent.getAction())) {
                    assertTrue("stage=restore-open-category",
                            intent.hasCategory(Intent.CATEGORY_OPENABLE));
                    assertEquals("stage=restore-open-type", "*/*", intent.getType());
                    assertFalse("stage=restore-open-multiple",
                            intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false));
                    assertTrue("stage=restore-open-grant", (intent.getFlags()
                            & Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0);
                    assertEquals("stage=restore-open-persistable", 0, intent.getFlags()
                            & Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
                    openSeen.set(true);
                    return new Instrumentation.ActivityResult(Activity.RESULT_OK,
                            new Intent().setData(BACKUP_URI)
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
                }
                return null;
            }
        };
        getInstrumentation().addMonitor(monitor);
        return monitor;
    }

    private static boolean canSave(AccessibilityNodeInfo node) {
        return named(node, "Save workspace") && node.isEnabled();
    }

    private void awaitMonitor(String stage, AtomicBoolean seen) {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            if (seen.get()) return;
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail(stage);
    }

    private void awaitAbsent(String stage, Predicate<AccessibilityNodeInfo> predicate) {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            if (findInApplication(predicate) == null) return;
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail(stage);
    }

    private void awaitBackupBytes() {
        // The exported notice is shown for only a few seconds, so observe it
        // in the same poll loop as the provider capture instead of sequentially.
        // Bytes are adopted only when the notice has been seen (set only
        // after the bridge write completes), the envelope magic matches,
        // and the length is stable across polls: never partial bytes and
        // never a previous run's capture (cleared at test start).
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        String lastState = "stage=export-bytes-file-missing";
        boolean noticeSeen = false;
        byte[] complete = null;
        do {
            if (findInApplication(n -> named(n, EXPORTED_NOTICE)) != null) {
                noticeSeen = true;
            }
            byte[] bytes = ImportTestProvider.readCapturedBackup(
                    getInstrumentation().getTargetContext());
            if (bytes != null && bytes.length >= MAGIC.length && startsWithMagic(bytes)) {
                if (complete != null && bytes.length == complete.length && noticeSeen) {
                    // The provider process already holds these bytes as its
                    // capture; restore reads them provider-side from /backup.
                    return;
                }
                complete = bytes;
                lastState = "stage=export-notice-not-seen";
            } else if (bytes == null) {
                complete = null;
                lastState = "stage=export-bytes-file-missing";
            } else if (bytes.length < MAGIC.length) {
                complete = null;
                lastState = "stage=export-bytes-file-short";
            } else {
                complete = null;
                lastState = "stage=export-bytes-magic-mismatch";
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail(lastState);
    }

    private static boolean startsWithMagic(byte[] bytes) {
        for (int i = 0; i < MAGIC.length; i++) {
            if (bytes[i] != MAGIC[i]) return false;
        }
        return true;
    }

    private void awaitNotice(String stage, String notice) {
        awaitVisible(stage, n -> named(n, notice), true).recycle();
    }

    private void confirmReplaceIfShown() {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            AccessibilityNodeInfo confirm = findInApplication(
                    n -> n.isVisibleToUser() && named(n, "Replace workspace"));
            if (confirm != null) {
                try {
                    assertTrue("stage=restore-replace-tap",
                            confirm.performAction(AccessibilityNodeInfo.ACTION_CLICK));
                } finally {
                    confirm.recycle();
                }
                return;
            }
            AccessibilityNodeInfo done = findInApplication(
                    n -> n.isVisibleToUser() && named(n, RESTORED_NOTICE));
            if (done != null) {
                done.recycle();
                return;
            }
            AccessibilityNodeInfo failed = findInApplication(
                    n -> n.isVisibleToUser() && named(n, RESTORE_FAILURE_NOTICE));
            if (failed != null) {
                failed.recycle();
                fail("stage=restore-failed-with-correct-passphrase");
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail("stage=restore-replace-not-shown");
    }

    private void setPassphraseField(String value) throws TimeoutException {
        // The dialog field carries a widget key but no semantics identifier;
        // its decoration label names the empty editable.
        click("stage=passphrase-tap", MainActivityBackupRouteTest::passphraseField);
        // Let Flutter bring the focused editor into view before typing.
        AccessibilityNodeInfo editor = awaitVisible("stage=passphrase-focus",
                n -> n.isEditable() && n.isFocused(), false);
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
        // The values use only ASCII letters, digits and hyphens.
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
            awaitIdle("passphrase-idle-timeout");
        }
        awaitPassphraseEdit(value);
    }

    private void setField(String id, String value) throws TimeoutException {
        setField(id, null, value);
    }

    private void setField(String id, String current, String value) throws TimeoutException {
        // Instrumentation key injection occasionally drops an entire entry
        // under emulator load: the editor is focused yet still empty after
        // typing. That one signature (edit-<id>-empty) is retried; every
        // other failure (click, focus, wrong text) fails on first attempt.
        for (int attempt = 0; ; attempt++) {
            try {
                setFieldOnce(id, current, value);
                return;
            } catch (AssertionError error) {
                String message = String.valueOf(error.getMessage());
                boolean droppedEntry = message.equals("stage=edit-" + id + "-empty");
                if (!droppedEntry || attempt >= 2) throw error;
            }
        }
    }

    private void setFieldOnce(String id, String current, String value) throws TimeoutException {
        // A populated manual field may no longer carry its identifier on the
        // editable node; its known current synthetic text identifies it instead.
        Predicate<AccessibilityNodeInfo> target = n -> field(n, id)
                || (current != null && n.isEditable() && current.equals(string(n.getText())));
        click("stage=set-" + id, target);
        // Let Flutter bring the focused editor into view. Scrolling while waiting
        // for focus or an edit can move it off screen before semantics update.
        AccessibilityNodeInfo editor = awaitVisible("stage=focus-" + id,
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
            awaitIdle("edit-" + id + "-idle-timeout");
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



    private void awaitIdle(String stage) throws TimeoutException {
        // UiAutomation.waitForIdle throws TimeoutException; convert it to a
        // stage-tagged assertion so the summary can name the failing stage,
        // retrying once while the emulator is loaded.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        while (true) {
            try {
                automation.waitForIdle(250, timeoutMillis);
                return;
            } catch (TimeoutException e) {
                if (SystemClock.uptimeMillis() >= deadline) {
                    fail("stage=" + stage);
                }
                SystemClock.sleep(pollMillis);
            }
        }
    }

    private void awaitPassphraseEdit(String value) {
        // The passphrase field is obscured, so its accessibility text never
        // equals the typed value. The focused editor carrying the expected
        // masked length is the strongest observable confirmation.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            AccessibilityNodeInfo node = findInApplication(
                    n -> passphraseField(n) && n.isFocused()
                            && string(n.getText()).length() == value.length());
            if (node != null) {
                node.recycle();
                return;
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail("stage=passphrase-edit-length");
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
        if (poll.exactWithoutId) fail("stage=edit-" + id + "-noid");
        if (poll.lastLength == 0) fail("stage=edit-" + id + "-empty");
        if (poll.lastLength > 0) fail("stage=edit-" + id + "-other");

        // Flutter may omit the editor entirely until scrolled back into view.
        AccessibilityNodeInfo match = findVisible(
                n -> fieldWithValue(n, id, value), true);
        if (match == null) fail("stage=edit-" + id + "-absent");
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
        reveal("stage=assert-" + id, n -> fieldWithValue(n, id, value)).recycle();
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
            default -> null;
        };
        return label != null && named(node, label);
    }

    private static boolean passphraseField(AccessibilityNodeInfo node) {
        // The production dialog exposes this editor under the stable
        // backup-passphrase-field accessibility identifier, like the
        // workspace editors; no label guessing.
        return node.isEditable() && field(node, "backup-passphrase-field");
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
