package org.kotoha.app;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.net.Uri;
import android.os.SystemClock;
import android.view.accessibility.AccessibilityNodeInfo;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Predicate;

/** Synthetic backup bytes on the emulator; ActivityMonitor stands in for DocumentsUI. */
@SuppressWarnings("deprecation") // Android SDK test APIs; no third-party test dependencies.
public final class MainActivityBackupRouteTest extends MainActivityTestBase {
    // Fixed synthetic workspace. Values stay in memory and on the ephemeral
    // emulator only; diagnostics never emit them.
    private static final String SOURCE_LANGUAGE = "en";
    private static final String TARGET_LANGUAGE = "fr";
    private static final String SOURCE = "backup route source";
    private static final String FLAGGED_SOURCE = "backup route flagged source";
    private static final String DIVERGED_TRANSLATION = "backup route translation diverged";
    private static final String TRANSLATION = "backup route translation";
    private static final String PASSPHRASE = "backup-route-passphrase-1";
    private static final String PASSPHRASE_FIELD_LABEL = "Passphrase";
    private static final String WRONG_PASSPHRASE = "backup-route-wrong-passphrase";
    private static final Uri BACKUP_URI =
            Uri.parse("content://org.kotoha.app.test.documents/backup");
    private static final byte[] MAGIC = "KOTOHA-BACKUP".getBytes(StandardCharsets.UTF_8);
    private static final String EXPORTED_NOTICE = "Encrypted backup exported.";
    private static final String RESTORE_FAILURE_NOTICE = "Could not restore the encrypted backup.";
    private static final String RESTORED_NOTICE = "Encrypted backup restored.";

    public MainActivityBackupRouteTest() {
        super(/* stageDiagnostics= */ true);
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

            openSeen.set(false);
            click("stage=restore-wrong-tap",
                    n -> named(n, "Restore encrypted backup") && n.isEnabled());
            awaitMonitor("stage=restore-open-not-seen", openSeen);
            setPassphraseField(WRONG_PASSPHRASE);
            click("stage=restore-wrong-confirm", n -> named(n, "Continue"));
            awaitNotice("stage=restore-failure-not-seen", RESTORE_FAILURE_NOTICE);
            // A rejected restore leaves the workspace untouched, flag included.
            assertField("translation-text-0", DIVERGED_TRANSLATION);
            awaitAbsent("stage=restore-flag-absent-before-restore",
                    n -> named(n, "Translation 1 needs review"));

            openSeen.set(false);
            click("stage=restore-tap",
                    n -> named(n, "Restore encrypted backup") && n.isEnabled());
            awaitRestoreOpen(openSeen);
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

    private void awaitMonitor(String stage, AtomicBoolean seen) {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            if (seen.get()) return;
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail(stage);
    }

    private void awaitRestoreOpen(AtomicBoolean seen) {
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        boolean buttonVisible = false;
        boolean buttonEnabled = false;
        do {
            if (seen.get()) return;
            AccessibilityNodeInfo restore = findInApplication(
                    n -> n.isVisibleToUser() && named(n, "Restore encrypted backup"));
            buttonVisible = restore != null;
            if (restore != null) {
                buttonEnabled = restore.isEnabled();
                restore.recycle();
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        if (seen.get()) return;
        if (!buttonVisible) fail("stage=restore-reopen-button-not-visible");
        fail(buttonEnabled
                ? "stage=restore-reopen-button-still-enabled"
                : "stage=restore-reopen-button-disabled-without-picker");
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
        // Restore derives the key before the outcome notice exists. Wait at
        // the current scroll position for the in-flight owner to release,
        // then poll in place for the notice node: it is shown for only a
        // few seconds, so a scrolling reveal() can miss the whole window.
        // The header item stays in the tree at this scroll position,
        // visible or not.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        do {
            AccessibilityNodeInfo restore = findInApplication(
                    n -> named(n, "Restore encrypted backup") && n.isEnabled());
            if (restore != null) {
                restore.recycle();
                do {
                    AccessibilityNodeInfo node = findInApplication(
                            n -> named(n, notice));
                    if (node != null) {
                        node.recycle();
                        return;
                    }
                    SystemClock.sleep(pollMillis);
                } while (SystemClock.uptimeMillis() < deadline);
                fail(stage);
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        fail(stage);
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
        // The dialog is a modal overlay: poll in place for its visible
        // editor instead of scrolling the list behind it.
        long deadline = SystemClock.uptimeMillis() + timeoutMillis;
        boolean tapped = false;
        do {
            AccessibilityNodeInfo node = findInApplication(
                    n -> n.isVisibleToUser() && passphraseField(n));
            if (node != null) {
                try {
                    assertTrue("stage=passphrase-tap",
                            node.performAction(AccessibilityNodeInfo.ACTION_CLICK));
                } finally {
                    node.recycle();
                }
                tapped = true;
                break;
            }
            SystemClock.sleep(pollMillis);
        } while (SystemClock.uptimeMillis() < deadline);
        if (!tapped) fail("stage=edit-backup-passphrase-field-absent");
        typeIntoFocusedEditor("stage=passphrase-focus", AccessibilityNodeInfo::isEditable,
                value, "passphrase-idle-timeout");
        awaitPassphraseEdit(value);
    }

    @Override
    void awaitIdle(String stage) throws TimeoutException {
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

    private static boolean passphraseField(AccessibilityNodeInfo node) {
        // The obscured dialog editable carries neither the semantics
        // identifier nor the decoration label on itself (runs 52030378323
        // and 52043807776); its ancestor subtree (the dialog content)
        // carries the Passphrase label node, as in 5fa8bfe.
        return node.isEditable()
                && (field(node, "backup-passphrase-field")
                        || named(node, PASSPHRASE_FIELD_LABEL)
                        || ancestorSubtreeNamed(node, PASSPHRASE_FIELD_LABEL));
    }

    private static boolean subtreeNamed(AccessibilityNodeInfo node, String label) {
        if (named(node, label)) return true;
        for (int i = 0; i < node.getChildCount(); i++) {
            AccessibilityNodeInfo child = node.getChild(i);
            boolean carries = child != null && subtreeNamed(child, label);
            if (child != null) child.recycle();
            if (carries) return true;
        }
        return false;
    }

    private static boolean ancestorSubtreeNamed(AccessibilityNodeInfo node, String label) {
        AccessibilityNodeInfo parent = node.getParent();
        while (parent != null) {
            boolean carries = subtreeNamed(parent, label);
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
}
