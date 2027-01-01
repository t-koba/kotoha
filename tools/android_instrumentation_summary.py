"""Write fixed, privacy-safe Android instrumentation outcomes.

Parses only Gradle instrumentation result XML (JUnit format) under a
results directory and reports validated allowlisted test IDs, outcomes,
counts, and (when present) the exact failing test method's bounded source
line and narrowly allowlisted failure stages. Never emits failure messages,
stack traces, arbitrary text, paths, source filenames, commands, raw logs,
package contents, or test output.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import stat
import xml.etree.ElementTree as ET
from collections.abc import Mapping
from pathlib import Path

from tools.ci_summary import run_metadata

# Keep the case IDs in sync with:
#   android/app/src/androidTest/java/org/kotoha/app/MainActivityPrivacyTest.java
#   android/app/src/androidTest/java/org/kotoha/app/MainActivityDraftRestartTest.java
#   android/app/src/androidTest/java/org/kotoha/app/MainActivityBackupRouteTest.java
#   android/app/src/androidTest/java/org/kotoha/app/TextImportTest.java
#   android/app/src/androidTest/java/org/kotoha/app/ModelPackageTest.java
#   android/app/src/evidenceRuntimeAndroidTest/java/org/kotoha/app/EvidenceRuntimeTest.java
#   android/app/src/evidenceRuntimeAndroidTest/java/org/kotoha/app/PlamoImportFlowTest.java
#   android/app/src/androidTest/java/org/kotoha/app/ProtectedKeyProviderTest.java
#   android/app/src/androidTest/java/org/kotoha/app/DraftCipherNativeJceTest.java
# Keys are "ClassName#methodName"; values are fixed public slugs.
_EXISTING_CASES = {
    "org.kotoha.app.MainActivityPrivacyTest#testSecureFlagTracksPauseResume": (
        "privacy-secure-flag-pause-resume"
    ),
    "org.kotoha.app.MainActivityPrivacyTest#testSecureFlagSuppressesScreenshotUntilResume": (
        "privacy-secure-flag-screenshot-suppressed"
    ),
    "org.kotoha.app.MainActivityDraftRestartTest#testSaveEncryptedDraft": (
        "draft-save-encrypted"
    ),
    "org.kotoha.app.MainActivityBackupRouteTest#testBackupExportRestoreRoundTrip": (
        "backup-export-restore-route"
    ),
    "org.kotoha.app.TextImportTest#testOptInNativeReadMemoryProfile": (
        "import-native-read-memory-profile"
    ),
    "org.kotoha.app.TextImportTest#testProviderReadAndClosureOnSuccessAndFailure": (
        "import-provider-read-closure"
    ),
    "org.kotoha.app.TextImportTest#testOpenRejectsMissingOrInvalidLimitBeforePicking": (
        "import-open-invalid-limit"
    ),
    "org.kotoha.app.TextImportTest#testActivityResultsCancelThenProviderSelection": (
        "import-activity-result-selection"
    ),
    "org.kotoha.app.TextImportTest#testSharedPickerPoolAllocatesDistinctCodes": (
        "import-picker-pool-distinct-codes"
    ),
    "org.kotoha.app.TextImportTest#testRequestCodesRecycleAfterCompletedCycles": (
        "import-request-codes-recycle"
    ),
    "org.kotoha.app.TextImportTest#testAbandonedCodesRemainReservedUntilTheirLateResult": (
        "import-abandoned-codes-reserved"
    ),
    "org.kotoha.app.TextImportTest#testBusyDetachAndLateResultCannotCompleteNewRequest": (
        "import-busy-detach-late-result"
    ),
    "org.kotoha.app.TextImportTest#testCrossPluginLateResultCannotCompleteModelSelection": (
        "import-cross-plugin-late-result"
    ),
    "org.kotoha.app.TextImportTest#testSupportedDocumentNamesAreAccepted": (
        "import-supported-document-names"
    ),
    "org.kotoha.app.TextImportTest#testColdStartTextShareIsInMemoryAndOneShot": (
        "text-share-cold-start-one-shot"
    ),
    "org.kotoha.app.TextImportTest#testWarmTextShareIgnoresFileAndMalformedIntents": (
        "text-share-warm-malformed-no-file"
    ),
    "org.kotoha.app.TextImportTest#testOversizedSharedTextIsRejectedBeforeDart": (
        "text-share-oversized-rejected"
    ),
    "org.kotoha.app.TextImportTest#testManifestAdvertisesPlainTextShareTarget": (
        "text-share-manifest-target"
    ),
    "org.kotoha.app.ModelPackageTest#testSafePathRejectsUnsafePathsAndCharacters": (
        "safe-path-unsafe-inputs"
    ),
    "org.kotoha.app.ModelPackageTest#testSafePathEnforcesLengthAndDepthBounds": (
        "safe-path-length-depth-bounds"
    ),
    "org.kotoha.app.ModelPackageTest#testResolveRejectsUnsafePathBeforeQuery": (
        "resolve-rejects-unsafe-path"
    ),
    "org.kotoha.app.ModelPackageTest#testResolveWalksNestedDirectoryAndReturnsTermsFile": (
        "resolve-nested-terms-file"
    ),
    "org.kotoha.app.ModelPackageTest#testResolveFailsClosedOnUnresolvableTree": (
        "resolve-unresolvable-fails-closed"
    ),
    "org.kotoha.app.ModelPackageTest#testSelectDirectoryRequestsTemporaryReadOnlyGrant": (
        "select-directory-read-only-grant"
    ),
    "org.kotoha.app.ModelPackageTest#testSelectionRequiresReadAccessToTree": (
        "selection-requires-read"
    ),
    "org.kotoha.app.ModelPackageTest#testReleaseAbandonsPendingSelectionAndIgnoresLateTree": (
        "release-abandons-pending-selection"
    ),
    "org.kotoha.app.ModelPackageTest#testReselectionAndDetachDropTreeReferenceWithoutGlobalRevoke": (
        "reselection-detach-drop-reference"
    ),
    "org.kotoha.app.ModelPackageTest#testRejectedContentResultIsNotRetainedOrGloballyRevoked": (
        "rejected-result-not-retained"
    ),
    "org.kotoha.app.ModelPackageTest#testReadWithoutSelectionFailsClosed": (
        "read-without-selection-fails-closed"
    ),
    "org.kotoha.app.ModelPackageTest#testReadFileRejectsUnknownArgumentsBeforeOpeningProvider": (
        "read-file-rejects-unknown-arguments"
    ),
    "org.kotoha.app.ModelPackageTest#testCancelledBlockedQueryRepliesImmediatelyAndFreesSlotOnce": (
        "cancelled-query-frees-slot"
    ),
    "org.kotoha.app.ModelPackageTest#testVerifyFilesSucceedsOnlyForExactSizeAndDigest": (
        "verify-files-exact-size-digest"
    ),
    "org.kotoha.app.ModelPackageTest#testVerifyFilesRejectsSizeMismatchAndExtraBytes": (
        "verify-files-size-mismatch"
    ),
    "org.kotoha.app.ModelPackageTest#testVerifyFilesFailsClosedWithoutSelectionOnInvalidInputAndAfterDetach": (
        "verify-files-invalid-input-detach"
    ),
    "org.kotoha.app.ModelPackageTest#testVerifyFilesUsesCallerSuppliedResourcePolicy": (
        "verify-files-caller-resource-policy"
    ),
    "org.kotoha.app.ModelPackageTest#testVerifyFilesRejectsInvalidResourcePolicy": (
        "verify-files-invalid-resource-policy"
    ),
    "org.kotoha.app.ModelPackageTest#testVerifyFilesReleaseAndDetachCancelInFlightStream": (
        "verify-files-cancel-in-flight"
    ),
    "org.kotoha.app.ModelPackageTest#testStorePackageRecoverListReadAndDeleteWithoutSaf": (
        "store-package-recover-list-delete"
    ),
    "org.kotoha.app.ModelPackageTest#testIndexedListUsesBoundedKeysetPagesAndDeletesRows": (
        "indexed-list-bounded-pages"
    ),
    "org.kotoha.app.ModelPackageTest#testIndexJournalRecovery": (
        "index-journal-recovery"
    ),
    "org.kotoha.app.ModelPackageTest#testStorePackageRejectsInvalidRequestsBeforeOpeningProvider": (
        "store-package-invalid-requests"
    ),
    "org.kotoha.app.ModelPackageTest#testStorePackageRejectsMismatchesAndDoesNotOverwrite": (
        "store-package-mismatch-no-overwrite"
    ),
    "org.kotoha.app.ModelPackageTest#testStorePackageAcceptsSingleLeadingBomManifest": (
        "store-package-single-bom-manifest"
    ),
    "org.kotoha.app.ModelPackageTest#testAbandonedRecoveryOnListPreservesCommitted": (
        "abandoned-recovery-preserves-committed"
    ),
    "org.kotoha.app.ModelPackageTest#testDeleteTombstoneCleanupFailureRetainsJournalForRecovery": (
        "delete-tombstone-retains-journal"
    ),
    "org.kotoha.app.ModelPackageTest#testReleaseCancelsStoreAndRemovesPrivateStaging": (
        "release-cancels-store-staging"
    ),
    "org.kotoha.app.ModelPackageTest#testRuntimeWeightLeasePreventsDeleteRace": (
        "runtime-weight-lease-prevents-delete"
    ),
    "org.kotoha.app.ModelPackageTest#testRuntimeWeightLengthMismatchRefusesLease": (
        "runtime-weight-length-mismatch-refuses-lease"
    ),
    "org.kotoha.app.ModelPackageTest#testCurrentReadsRejectLegacyMetadata": (
        "model-reads-reject-legacy-metadata"
    ),
    "org.kotoha.app.ModelPackageTest#testUserLocalPackageNeedsNoSignatureAndIsLeasable": (
        "model-user-local-no-signature-leasable"
    ),
    "org.kotoha.app.ModelPackageTest#testLegacyStoreFormatsAreRefusedWithoutMutation": (
        "legacy-store-formats-refused"
    ),
}
_PROTECTED_KEY_CASES = {
    "org.kotoha.app.ProtectedKeyProviderTest#testRoundTripReuseAndTamperRejection": (
        "protected-key-round-trip-tamper-rejection"
    ),
    "org.kotoha.app.ProtectedKeyProviderTest#testMissingAliasDoesNotGenerate": (
        "protected-key-missing-alias-no-generate"
    ),
    "org.kotoha.app.ProtectedKeyProviderTest#testIncompatibleEntryIsNotReplaced": (
        "protected-key-incompatible-not-replaced"
    ),
    "org.kotoha.app.ProtectedKeyProviderTest#testConcurrentFirstUsePreservesEveryFrame": (
        "protected-key-concurrent-first-use"
    ),
    "org.kotoha.app.ProtectedKeyProviderTest#testFileNoReplaceAndFailClosed": (
        "protected-key-file-no-replace-fail-closed"
    ),
}
# Synthetic native lifecycle coverage runs in ordinary opt-in CI.
_EVIDENCE_RUNTIME_CASES = {
    "org.kotoha.app.EvidenceRuntimeTest#testNativeFailureAndCancellationTearDownBeforePackageLeaseRelease": (
        "evidence-runtime-native-failure-cancel-teardown-order"
    ),
    "org.kotoha.app.EvidenceRuntimeTest#testF01RuleExamplesAreConsistent": (
        "evidence-runtime-f01-rule-fixtures"
    ),
}
# Real PLaMo inference is a separate suite and runs only after explicit license
# authorization in the Android evidence workflow.
_EVIDENCE_RUNTIME_PLAMO_CASES = {
    "org.kotoha.app.EvidenceRuntimeTest#testRealPlamoTranslatesOnEmulator": (
        "evidence-runtime-plamo-real-model-translation"
    ),
}
_EVIDENCE_RUNTIME_PLAMO_RESOURCE_PROBE_CASES = {
    "org.kotoha.app.EvidenceRuntimeTest#testNativePlamoResourceMemoryProbe": (
        "evidence-runtime-plamo-native-resource-probe"
    ),
}
_EVIDENCE_RUNTIME_PLAMO_IMPORT_CASES = {
    "org.kotoha.app.PlamoImportFlowTest#testSelectedFolderImportCopyAndFreshSelection": (
        "evidence-runtime-plamo-selected-folder-import-flow"
    ),
}
# Native JCE AES/GCM helper runtime on the emulator (not MethodChannel
# end-to-end, physical device, or app-restart coverage). Keep in sync with
# android/app/src/androidTest/java/org/kotoha/app/DraftCipherNativeJceTest.java.
_DRAFT_CIPHER_CASES = {
    "org.kotoha.app.DraftCipherNativeJceTest#testNistAes256GcmKnownVector": (
        "draft-cipher-native-jce-nist-vector"
    ),
    "org.kotoha.app.DraftCipherNativeJceTest#testRoundTripSealThenOpen": (
        "draft-cipher-native-jce-round-trip"
    ),
    "org.kotoha.app.DraftCipherNativeJceTest#testOpenRejectsWrongKeyAadAndTamperedTag": (
        "draft-cipher-native-jce-auth-failure"
    ),
    "org.kotoha.app.DraftCipherNativeJceTest#testSealAndOpenLeaveCallersInputsUnmodified": (
        "draft-cipher-native-jce-input-immutability"
    ),
    "org.kotoha.app.DraftCipherNativeJceTest#testMalformedKeyNonceAndCiphertextFailClosed": (
        "draft-cipher-native-jce-malformed-fail-closed"
    ),
}
SUITES = {
    "android-existing": _EXISTING_CASES,
    "android-draft-restore": {
        "org.kotoha.app.MainActivityDraftRestartTest#testRestoreEncryptedDraft": (
            "draft-restore-after-force-stop"
        ),
    },
    "android-protected-key": _PROTECTED_KEY_CASES,
    "android-draft-cipher": _DRAFT_CIPHER_CASES,
    "android-evidence-runtime": _EVIDENCE_RUNTIME_CASES,
    "android-evidence-runtime-plamo": _EVIDENCE_RUNTIME_PLAMO_CASES,
    "android-evidence-runtime-plamo-resource-probe": _EVIDENCE_RUNTIME_PLAMO_RESOURCE_PROBE_CASES,
    "android-evidence-runtime-plamo-import": _EVIDENCE_RUNTIME_PLAMO_IMPORT_CASES,
}
_FAILURE_FRAME = re.compile(
    r"(?m)^[\t ]*at (?P<class>org\.kotoha\.app\.[A-Za-z][A-Za-z0-9_]*)\."
    r"(?P<method>[A-Za-z][A-Za-z0-9_]*)\("
    r"(?P<file>[A-Za-z][A-Za-z0-9_]*\.java):(?P<line>[1-9][0-9]{0,4})\)"
)


class _Unavailable(Exception):
    """An internal, fixed reason code, never XML or tool text."""


def _positive_int(value: str) -> int:
    if not re.fullmatch(r"[1-9][0-9]{0,19}", value):
        raise ValueError
    return int(value, 10)


def _local_name(tag: str) -> str:
    if not isinstance(tag, str):
        raise ValueError
    return tag.rsplit("}", 1)[-1]


def _read_result_file(path: Path, *, max_file_bytes: int) -> bytes:
    try:
        if path.is_symlink():
            raise _Unavailable("unsupported_result")
        st = path.stat(follow_symlinks=False)
        if not stat.S_ISREG(st.st_mode):
            raise _Unavailable("unsupported_result")
        if st.st_size > max_file_bytes or st.st_size <= 0:
            if st.st_size <= 0:
                raise _Unavailable("unsupported_result")
            raise _Unavailable("output_too_large")
        flags = os.O_NOFOLLOW | os.O_NONBLOCK
        with open(path, "rb", buffering=0, opener=lambda name, mode: os.open(name, mode | flags)) as source:
            if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
                raise _Unavailable("unsupported_result")
            raw = source.read(max_file_bytes + 1)
            if len(raw) > max_file_bytes or source.read(1):
                raise _Unavailable("output_too_large")
            if not raw:
                raise _Unavailable("unsupported_result")
            return raw
    except _Unavailable:
        raise
    except OSError:
        raise _Unavailable("unsupported_result")


def _failure_test_line(text: str, classname: str, name: str) -> int | None:
    expected_file = classname.rsplit(".", 1)[-1] + ".java"
    for frame in _FAILURE_FRAME.finditer(text):
        if (
            frame.group("class") == classname
            and frame.group("method") == name
            and frame.group("file") == expected_file
        ):
            return int(frame.group("line"))
    return None


_BACKUP_ROUTE_STAGE = re.compile(
    r"(?:(?:junit\.framework\.AssertionFailedError|java\.lang\.AssertionError): )?"
    r"(stage=(?:"
    r"export-(?:bytes-file-missing|bytes-file-short|bytes-magic-mismatch|bytes-not-captured|create-category|create-grant|create-not-seen"
    r"|create-title|create-type|notice-not-seen|passphrase-confirm|tap)"
    r"|passphrase-(?:edit-length|focus|idle-timeout|tap)"
    r"|restore-(?:confirm|failed-with-correct-passphrase|failure-not-seen|flag-absent-before-restore|flag-not-restored|mark-reviewed"
    r"|notice-not-seen|open-category|open-grant|open-multiple|open-not-seen"
    r"|open-persistable|open-type|reopen-button-(?:disabled-without-picker|not-visible|still-enabled)"
    r"|replace-not-shown|replace-tap|tap"
    r"|wrong-confirm|wrong-tap)"
    r"|setup-(?:english|flag-not-shown|language-menu|save-available)"
    r"|(?:assert|edit|focus|set)-(?:source-language|source-text|target-language-0|translation-text-0|backup-passphrase-field)(?:-(?:absent|empty|idle-timeout|other|noid))?"
    r"))"
)


_DRAFT_SAVE_FIELD = (
    r"(?:source-language|source-text|target-language-[01]|"
    r"translation-text-[01])"
)
_DRAFT_SAVE_STAGE = re.compile(
    r"(?:(?:junit\.framework\.AssertionFailedError|java\.lang\.AssertionError): )?"
    rf"(?:stage=(setup-(?:english|language-menu|save-available)"
    rf"|(?:assert|focus|set)-{_DRAFT_SAVE_FIELD}"
    rf"|edit-{_DRAFT_SAVE_FIELD}-(?:absent|empty|other|noid))"
    r"|(?:Visible accessibility state unavailable: )?"
    r"(target-language-1|translation-text-1|interface language menu|English|save available"
    r"|add translation|first review flag|end of cards|unexpected second review flag"
    r"|save workspace|save result|save failure notice))"
)


_PLAMO_IMPORT_STAGE = re.compile(
    r"(?:(?:junit\.framework\.AssertionFailedError|java\.lang\.AssertionError): )?"
    r"(stage=(?:setup-(?:english|language-menu|save-available)"
    r"|plamo-(?:english|japanese)-terms-(?:missing|size|sha256)"
    r"|tree-(?:read-grant|not-persistable|no-write-grant)"
    r"|import-local-plamo|picker-(?:folder|confirm)(?:-(?:window|target|button|action|launch))?"
    r"|terms-(?:title|package-id|user-local-provenance|verified-count"
    r"|model-digest|english-digest|japanese-digest|english-text|japanese-text)"
    r"|accept-terms|session-active"
    r"|copy-(?:open|consent-title|confirm|success-not-seen)"
    r"|verify-open|integrity-(?:consent-title|confirm|success-not-seen)"
    r"|binding-active|runtime-unavailable|selection-count|unexpected-runtime-permission))"
)


def _parse_cases_in_document(
    raw: bytes,
    allowlist: Mapping[str, str],
    cases: dict[str, dict[str, str | int]],
) -> None:
    # Require strict UTF-8 before the DTD/entity scan so non-UTF-8
    # encodings (for example UTF-16) cannot smuggle DOCTYPE/ENTITY past
    # an ASCII scan. NUL bytes never occur in valid UTF-8 Gradle JUnit
    # XML and always occur in UTF-16/UTF-32 ASCII text, so refuse them.
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise ValueError
    if "\x00" in text:
        raise ValueError
    upper = text.upper()
    if "<!DOCTYPE" in upper or "<!ENTITY" in upper:
        raise ValueError
    try:
        root = ET.fromstring(raw)
    except (ET.ParseError, ValueError, RecursionError):
        raise ValueError
    root_tag = _local_name(root.tag)
    if root_tag == "testsuites":
        suites = list(root)
    elif root_tag == "testsuite":
        suites = [root]
    else:
        raise ValueError
    pending = list(suites)
    seen_in_document = 0
    while pending:
        element = pending.pop()
        if not isinstance(element.tag, str):
            raise ValueError
        tag = _local_name(element.tag)
        if tag == "testsuite":
            pending.extend(list(element))
            continue
        if tag != "testcase":
            continue
        classname = element.get("classname")
        name = element.get("name")
        if not isinstance(classname, str) or not isinstance(name, str):
            raise ValueError
        if not classname or not name or len(classname) > 256 or len(name) > 256:
            raise ValueError
        key = f"{classname}#{name}"
        slug = allowlist.get(key)
        if slug is None or slug in cases:
            raise ValueError
        failed = False
        skipped = False
        item: dict[str, str | int] = {"id": slug}
        for child in list(element):
            if not isinstance(child.tag, str):
                raise ValueError
            child_tag = _local_name(child.tag)
            if child_tag == "failure" or child_tag == "error":
                failed = True
                text = "".join(child.itertext())
                line = _failure_test_line(text, classname, name)
                if line is not None:
                    item.setdefault("failure_test_line", line)
                first_line = text.strip().partition("\n")[0]
                if slug == "backup-export-restore-route":
                    stage_tag = _BACKUP_ROUTE_STAGE.fullmatch(first_line)
                    if stage_tag:
                        item.setdefault("failure_stage", stage_tag.group(1))
                if slug == "draft-save-encrypted":
                    stage = _DRAFT_SAVE_STAGE.fullmatch(first_line)
                    if stage:
                        label = stage[1] or stage[2]
                        item.setdefault("failure_stage", label.replace(" ", "-").lower())
                if slug == "evidence-runtime-plamo-selected-folder-import-flow":
                    stage = _PLAMO_IMPORT_STAGE.fullmatch(first_line)
                    if stage:
                        item.setdefault("failure_stage", stage.group(1))
            elif child_tag == "skipped":
                skipped = True
        if failed:
            outcome = "failed"
        elif skipped:
            outcome = "skipped"
        else:
            outcome = "passed"
        item["outcome"] = outcome
        cases[slug] = item
        seen_in_document += 1
        if seen_in_document > len(allowlist):
            raise ValueError


def _collect_cases(
    results_dir: Path,
    allowlist: Mapping[str, str],
    *,
    max_files: int,
    max_file_bytes: int,
    max_total_bytes: int,
) -> dict[str, dict[str, str | int]]:
    try:
        root_stat = results_dir.lstat()
    except FileNotFoundError:
        raise _Unavailable("results_root_missing")
    except NotADirectoryError:
        raise _Unavailable("results_root_not_directory")
    except OSError:
        raise _Unavailable("results_unreadable")
    if stat.S_ISLNK(root_stat.st_mode):
        raise _Unavailable("results_root_symlink")
    if not stat.S_ISDIR(root_stat.st_mode):
        raise _Unavailable("results_root_not_directory")
    try:
        entries = sorted(results_dir.iterdir())
    except OSError:
        raise _Unavailable("results_unreadable")
    files = [entry for entry in entries if entry.suffix == ".xml" and not entry.is_symlink()]
    # Standard Gradle `connectedDebug` results nest under `connected/debug/`.
    # Accept that exact subdirectory without following symlinks. Only direct
    # children of `results_dir` and of `results_dir/debug` are in scope.
    debug_dir = results_dir / "debug"
    try:
        debug_is_link = debug_dir.is_symlink()
    except OSError:
        raise _Unavailable("results_unreadable")
    if not debug_is_link:
        try:
            debug_is_dir = debug_dir.is_dir()
        except OSError:
            raise _Unavailable("results_unreadable")
        if debug_is_dir:
            try:
                debug_entries = sorted(debug_dir.iterdir())
            except OSError:
                raise _Unavailable("results_unreadable")
            debug_files = [
                entry
                for entry in debug_entries
                if entry.suffix == ".xml" and not entry.is_symlink()
            ]
            if debug_files:
                files = sorted(files + debug_files)
    # Ignore non-XML sidecars and symlinked XML entries; never follow them.
    if not files:
        raise _Unavailable("no_allowed_xml")
    if len(files) > max_files:
        raise _Unavailable("too_many_files")
    total = 0
    cases: dict[str, dict[str, str | int]] = {}
    for path in files:
        remaining = max_total_bytes - total
        if remaining <= 0:
            raise _Unavailable("output_too_large")
        raw = _read_result_file(
            path, max_file_bytes=min(max_file_bytes, remaining)
        )
        total += len(raw)
        try:
            _parse_cases_in_document(raw, allowlist, cases)
        except (ValueError, RecursionError):
            raise _Unavailable("unsupported_result")
    if not cases:
        raise _Unavailable("unsupported_result")
    if len(cases) > len(allowlist):
        raise _Unavailable("unsupported_result")
    return cases


def build_summary(
    env: Mapping[str, str],
    suite: str,
    results_dir: Path,
    *,
    max_files: int,
    max_file_bytes: int,
    max_total_bytes: int,
) -> dict[str, object]:
    metadata = run_metadata(env)
    allowlist = SUITES.get(suite)
    if allowlist is None or max_files <= 0 or max_file_bytes <= 0 or max_total_bytes <= 0:
        raise ValueError
    cases: dict[str, dict[str, str | int]] = {}
    availability = "unavailable"
    reason: str | None = None
    try:
        cases = _collect_cases(
            results_dir, allowlist,
            max_files=max_files, max_file_bytes=max_file_bytes, max_total_bytes=max_total_bytes,
        )
    except _Unavailable as error:
        reason = error.args[0]
    else:
        if set(cases) == set(allowlist.values()):
            availability = "available"
        else:
            availability = "incomplete"
            reason = "incomplete_case_set"
    ordered = [cases[slug] for slug in sorted(cases)]
    counts = {
        "total": len(ordered),
        "passed": sum(1 for item in ordered if item["outcome"] == "passed"),
        "failed": sum(1 for item in ordered if item["outcome"] == "failed"),
        "skipped": sum(1 for item in ordered if item["outcome"] == "skipped"),
    }
    return {
        "schema_version": 2,
        **metadata,
        "suite": suite,
        "availability": availability,
        "reason": reason,
        "counts": counts,
        "cases": ordered,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=sorted(SUITES), required=True)
    parser.add_argument("--results-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--max-files", required=True, help="Positive bound on XML files read")
    parser.add_argument("--max-file-bytes", required=True, help="Positive bound per XML file")
    parser.add_argument("--max-total-bytes", required=True, help="Positive bound across XML files")
    args = parser.parse_args()
    try:
        summary = build_summary(
            os.environ, args.suite, args.results_dir,
            max_files=_positive_int(args.max_files),
            max_file_bytes=_positive_int(args.max_file_bytes),
            max_total_bytes=_positive_int(args.max_total_bytes),
        )
        encoded = json.dumps(summary, sort_keys=True, separators=(",", ":")) + "\n"
        args.output.write_bytes(encoded.encode("utf-8"))
    except (OSError, ValueError):
        parser.exit(2, "Unable to write sanitized Android instrumentation summary\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
