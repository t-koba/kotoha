# Native text-export overwrite audit

## Export contract

On macOS and Windows, the translation editor requests a save location through the locked `file_selector` package. If the user cancels, the draft is unchanged; after a location is returned, Kotoha passes the content to the exporter as UTF-8: either only the chosen translation (`lib/main.dart`, `_exportTranslation`) or one reversible plain-text document holding the source and all translations (`_exportWorkspace`, formatted by `lib/workspace_export.dart`); the same format can be read back by the Restore action. The exporter stages the encoded bytes in a unique, operation-owned sibling directory and replaces the selected path only after the staged write completes. It does not read the old destination's contents. A failure before replacement leaves the previous bytes intact; an error after replacement may leave the new file in place. Cleanup removes only the operation-owned staged file and directory; it is not secure erasure.

Overwrite confirmation is app-level and shared by both explicit desktop exports. After the save location resolves and `contentBuilder()` returns non-empty content, `_exportToFile` checks the selected path itself with `File.existsSync()`. If a file is there, an in-app `AlertDialog` asks “Replace existing file?” (“既存のファイルを上書きしますか？” in Japanese) and explains that exporting replaces it; Cancel returns without calling the exporter, while the existing localized “Export”/“書き出す” confirm button proceeds with replacement intent; a path absent at check time is create-only at commit, so a file appearing in between is not overwritten and the export fails. This disclosure is independent of the over-limit workspace warning, which is still shown when applicable. Kotoha does not rely on the native save panel for this confirmation and makes no claim about the native panel's overwrite behavior; the native panel UI test does not exercise it.

The real-filesystem failure-injection test forces a partial staging write, then checks that the old destination bytes remain and staging is removed. A separate success test checks the exact UTF-8 bytes and cleanup. The platform CI results below show both tests executing on macOS and Windows.

## Reversible v4 format and restore

Workspace text exports use only `Kotoha workspace export v4`: escaped source,
translation and glossary fields, with an explicit review flag per translation.
The parser accepts LF and CRLF structural line endings, but rejects older Kotoha
export versions, malformed fields, unknown escapes and missing final newlines.
It does not infer field boundaries. Restore accepts at most 8 MiB; export warns
before saving a larger, non-restorable text file.

The encrypted draft and portable-backup payload use only JSON
`format_version: 3`, with a review flag per translation and a glossary array.
Version 1 and 2 payloads are not migrated or read. The app reports an
unsupported format and leaves stored bytes unchanged; restoring an older
picked export likewise leaves that file untouched. Current-format save still
uses the authenticated, readback-verified transaction and revision check;
actual interrupted saves retain their explicit recovery flow.

Field values escape backslash, carriage return, line feed and NUL (`\0`), and
unpaired UTF-16 surrogates as uppercase `\uXXXX`, so valid workspace exports
round-trip exactly. Restore replaces unpaired surrogates only when applying to
Flutter text fields, after disclosure; the picked file is never changed. It
confirms replacement of a nonempty workspace and rechecks edits after each
dialog. Picker cancellation, unsupported formats, oversize input and read
failures leave the workspace unchanged. Native mobile adapters reject wrong
file types and oversize input before returning bytes. The Windows clipboard
path refuses raw NUL because `CF_UNICODETEXT` is NUL-terminated; the escaped
workspace export remains the safe text route.

## Native overwrite consent

The lock pins `file_selector_windows` 0.9.3+6 (archive SHA-256 `fbefc5fb92c6d3cbe8d284a2cd971b593bb07d2cd6da8557b81a862250b4acec`) and `file_selector_macos` 0.9.5+2 (archive SHA-256 `d785431f1910aac8a50e5c492cae912320158030a88703c67b9ef7f1f96fd7ba`). Pub metadata reports those same archive hashes. Their upstream tags resolve to Windows commit `9854cd5607da4001f2dd3cbdcd6903202d28958c` and macOS commit `f2c6798b45a7ae936feb6798fe45cb51f832dc18`; each tag's `pubspec.yaml` declares the locked version. Inspected source hashes: Windows plugin `17e0345a6c0a508986d7d2100ecd04880339b40459c46bb1c14370cbce4b2d3e`, Windows option controller `b35502bb981c2e19b201c2c0bd7202dc25d0b255ac5fef66fec4b80da63e4d4e`, and macOS Swift plugin `2ce6820e865f645c7823c82091d1df2a3a2f36662add35fd75d509b9a5bcc24d`. The locked archive bytes were not independently compared with extracted tag contents, so archive-to-tag byte identity remains unverified.

- **Windows:** the pinned plugin selects its save-dialog mode, which creates `CLSID_FileSaveDialog`. Kotoha's save request does not request folder or multiple selection. When plugin options are added, the implementation ORs them into the dialog's existing flags and forwards the flags to `IFileDialog::SetOptions`; it does not clear `FOS_OVERWRITEPROMPT`. Microsoft documents `FOS_OVERWRITEPROMPT` as the default for the Common Item Dialog's Save mode and as prompting before replacement of an existing same-name file. The inspected path therefore retains the documented native prompt. Sources: [pinned plugin](https://github.com/flutter/packages/blob/9854cd5607da4001f2dd3cbdcd6903202d28958c/packages/file_selector/file_selector_windows/windows/file_selector_plugin.cpp), [pinned controller](https://github.com/flutter/packages/blob/9854cd5607da4001f2dd3cbdcd6903202d28958c/packages/file_selector/file_selector_windows/windows/file_dialog_controller.cpp), [Microsoft Common Item Dialog](https://learn.microsoft.com/en-us/windows/win32/shell/common-file-dialog), [`FILEOPENDIALOGOPTIONS`](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/ne-shobjidl_core-_fileopendialogoptions).
- **macOS:** the pinned plugin creates an `NSSavePanel` and presents it through the standard sheet/modal APIs; it sets no overwrite-related option and installs no delegate that suppresses the panel's replacement behavior. Apple's AppKit documentation says the Save panel asks whether to replace an existing file when the chosen name already exists. This supports a source-and-API-level confirmation path for the locked implementation, not an observation of a user's interaction. Source: [pinned plugin](https://github.com/flutter/packages/blob/f2c6798b45a7ae936feb6798fe45cb51f832dc18/packages/file_selector/file_selector_macos/macos/file_selector_macos/Sources/file_selector_macos/FileSelectorPlugin.swift); [Apple AppKit documentation](https://developer.apple.com/documentation/appkit/nsopensavepaneldelegate/panel(_:userenteredfilename:confirmed:)).

The exporter does not show a second prompt or change the chooser's options; it begins only after the chooser returns a path. No test has selected an existing destination in the native dialog, pressed Cancel on its replacement alert, or confirmed replacement. Thus no native user interaction is claimed.

## Access-control preservation

Staging and replacement preserve the destination's measured access restrictions before plaintext is written or the final name is replaced. Required metadata-preservation failures abort without replacing the destination.

Create-only commits use a platform-native no-replace move first: `MoveFileExW(staged, destination, 0)` on Windows (with `MOVEFILE_REPLACE_EXISTING` `0x1` and `MOVEFILE_COPY_ALLOWED` `0x2` clear), `renameat2(AT_FDCWD=-100, staged, AT_FDCWD=-100, destination, RENAME_NOREPLACE=1<<0)` on Linux, and `renamex_np(staged, destination, RENAME_EXCL=0x4)` on macOS. Each fails if the destination exists, closing the app-level check-to-commit window without a replacing rename. Hard-link creation is used only when the native primitive itself is unavailable (`ENOSYS`/`EINVAL` on Linux, `ENOTSUP`/`EINVAL` on macOS, `ERROR_NOT_SAME_DEVICE`/`ERROR_CALL_NOT_IMPLEMENTED` on Windows); a destination-exists failure does not trigger the fallback. If neither strategy succeeds, the export aborts with one fixed error message. Sources: [Microsoft MoveFileExW](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-movefileexw), [Linux UAPI fs.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/fs.h), [rename(2)](https://man7.org/linux/man-pages/man2/rename.2.html), [Apple darwin-xnu stdio.h](https://github.com/apple/darwin-xnu/blob/master/bsd/sys/stdio.h).

- **macOS:** for an existing destination, path-based `stat` and `acl_get_file(ACL_TYPE_EXTENDED)` inspect ownership, mode, and ACL without opening file data. `stat$INODE64` is used on x86_64 and plain `stat` on arm64. Before staging writes, inherited file ACL entries are removed individually with `acl_get_entry`, `acl_delete_entry`, and `acl_set_file` (whole-file `acl_delete_file_np` returned `ENOTSUP` on the hosted runner). The exporter opens a write-only stage handle, applies the destination owner/group/mode and ACL to the empty stage, then writes through that handle. When the destination has no extended ACL, inherited file ACL entries are removed; a new destination retains the selected parent directory's default ACL inheritance. The exact export test passed on macOS 26.7.2 arm64 and macOS 15.7.9 x86_64 in CI on SHA `186136ba3592e57b08a7af1c59c51350759b6e3c` (17 passed, 4 skipped on each architecture); the suite includes deny-read ACL staging/replacement, ACL-free replacement under an ACL-inheriting parent, parent-default ACL behavior, exact bytes, and partial-write preservation/cleanup.
- **Windows:** for an existing destination, the exporter reads the DACL with `GetNamedSecurityInfoW` and applies it as a protected DACL to the empty stage before writing. It holds a write-only stage handle open so it need not reopen the path after applying restrictions. `ReplaceFileW` is used with flags `0`, without `IGNORE_ACL_ERRORS` or `IGNORE_MERGE_ERRORS`; errors propagate. New destinations use the selected directory's inherited ACL path. Their create-only commit first calls `MoveFileExW` with flags `0`; only `ERROR_NOT_SAME_DEVICE` or `ERROR_CALL_NOT_IMPLEMENTED` falls back to `CreateHardLinkW`, which creates the final name only when it is absent. [Microsoft CreateHardLinkW](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-createhardlinkw). The Windows debug-build check on Windows Server 2025 passed on SHA `186136ba3592e57b08a7af1c59c51350759b6e3c`; its export test reported 14 passed and 7 skipped, including protected-DACL preservation, parent-default DACL behavior, exact output, and partial-write preservation/cleanup.
- **Linux host tests:** the POSIX path uses a private staging directory and preserves owner/group/mode plus the exact access ACL for an existing destination; new staged files retain the selected parent directory's default ACL. The post-create `chmod(0700)` prevents inherited default ACL entries from making staged plaintext accessible to other users. The current Flutter CI test job passed. Kotoha currently has no Linux desktop export action; these tests exercise host filesystem behavior and do not establish a supported Linux export feature.

These tests do not promise timestamps, file flags, extended attributes, resource forks, hard-link identity, creation-time semantics, power-loss durability, behavior on every filesystem/filter driver, or safety against concurrent external modification of a destination that existed when the export was selected. For a create-only export, a destination that appears after the app-level presence check is not replaced: the native no-replace move fails and no replacing path is attempted; unsupported platforms and native commit failures abort. No crash-durability guarantee is made.

## Native UI test boundary

The macOS debug job runs on GitHub's `xcode-27` image (macOS 27, Apple
Silicon) because Apple's `XCUIVoiceOverService` is available to UI tests on
macOS 27. Sources: [Apple `XCUIVoiceOverService`](https://developer.apple.com/documentation/xcuiautomation/xcuivoiceoverservice)
and [GitHub's Xcode 27 runner image](https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available).

Kotoha keeps each localized field label visible next to its editor. The
Flutter widget test verifies the framework semantics node's label, identifier,
editable role, value and content locale; that does not show that macOS exposes
the name on its native text field. The exact `xcode-27` job in CI run
`52627991676` on SHA `d716e73f489f36394508f163300214c18a74bc97` failed at the
source-language editor lookup with “The native source-language editor has no
accessible name” (`vcs-read/12a881757f534be29d3f2034e4837da2`,
`vcs-read/d43d0fa64fc74864aa3329d5776589af`). Its retained accessibility
hierarchy shows native `TextField` elements without labels (`vcs-read/254a7c98109c4124951dc46ee57a599f`,
`vcs-read/886c68ebed164817912f65a9758374bd`). The failure happens before the
VoiceOver utterance assertion, synthetic typing, native `NSSavePanel`, or the
cancellation and draft-retention checks. The XCTest keeps those native role
and field-name assertions for a future fix; none of those later steps passed
together in this run.

This matches Flutter's macOS text-field issue [#120779](https://github.com/flutter/flutter/issues/120779),
which remains open and has a Flutter maintainer comment reporting that the
label/hint still fail on Flutter 3.50.1, and [#197101](https://github.com/flutter/flutter/issues/197101),
closed as a duplicate. The latter describes the macOS `FlutterTextPlatformNode`
returning a hidden `FlutterTextField` without forwarding the semantic name and
hint to native accessibility attributes. These are upstream reports, while
Kotoha's exact CI run independently reproduces the missing native name
(receipts `e97467dbde42b6683e8dcee66c234d2f59ac0d66df6fedde84b6853e5a186741`,
`e3c403d722854d71c2363746d6c098b0a644e70ce2894bc55aaca3e5ae6aa080`,
`10f4c8b6cde9c4fb7365a078df3beeb8434ca099059abf71428e7b10c4d30653`,
`db7ab94576e8470b9cffa1c40526223d08bcd675caefd01b7329973d1a46693e`). A
framework semantics-tree pass or adjacent visible label is not native editor
accessibility. No supported app-level route has been established; do not add an
engine fork or unmeasured native workaround. Keep the macOS editor-name gate
open until a relevant Flutter macOS embedder fix is available and the exact
native VoiceOver job passes.

The earlier macOS CI run `52213458270` on SHA `3792efdce3bcf6a93a9f796406a920e4dedaaf30`
predates this route: its retained `macos-ci-stage-summary-1/macos-ci-stage-summary.json`
records `native_export_ui_test=skipped` and `native_cancel=success`. That
successful Cancel stage combines a test-only Flutter target
(`integration_test/macos_export_panel_test.dart`) with XCUI: the Flutter target
seeds a synthetic draft and invokes the workspace export callback with a
recording writer; XCUI cancels the real native panel; then the Flutter target
checks that no write or error occurred and the draft remains. It does not
verify VoiceOver or accessibility in the ordinary workspace. The earlier
result does not establish the native editor name. XCTest's direct typing and
button clicks, even after a future label fix, will not prove that VoiceOver's
activation gesture invokes those controls; the test also does not exercise
overwrite confirmation or establish how a user interprets the speech.
