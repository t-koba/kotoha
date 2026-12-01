# Distribution evidence gates (F38)

This note records the evidence boundary for design §22's quality/distribution
stage and acceptance-matrix item F38. It is a status record, not a release
announcement, signing manifest, bill of materials or acceptance result.

## Rule

No Kotoha build is described as a verified platform package or shipped
translation product until all of the following are retained together. No
platform signing or notarisation identity is available. The macOS Xcode project
currently requests ad-hoc code signing (`CODE_SIGN_IDENTITY = "-"`); that is not
a developer identity and must not be described as one. The CI artifact route
disables Xcode signing where possible and retains the strict nested-signature
check; only signatures explicitly proven ad hoc and identity-free may be
removed, while identified or ambiguous states fail closed. The exact Mac
artifact run on published SHA `e3bc5518993a8c47de439a8921e3756f2e30bc92` still
failed at `FlutterMacOS.framework`. Review-pending commit `23566d5` also sets
`CODE_SIGNING_REQUIRED=NO` so Flutter's embed script skips its manual signing
path; it cannot remove signatures already embedded in an SDK framework, and its
hosted effect is unverified. Exact signature and notarisation state must be
recorded; build success alone proves neither installability, platform support
nor release readiness.
The Android artifact check validates the ZIP and rejects JAR signature entries
or any recognized APK Signing Block; malformed recognized blocks or unreadable
ZIP/signature structures fail rather than being treated as evidence of absence.
Android release APKs require user-supplied signing before installation; debug
builds are validation artifacts only.

1. the exact unsigned artifact, its hash and source revision, with a plain
   disclosure of the verified signature state and applicable notarisation
   state; no signing or notarisation identity or credentials exist for any
   target platform, and none will be obtained;
2. the selected dependency graph at the built revision, with source, licence and
   notice evidence for every component actually linked or bundled;
3. an acceptance record matching the documented capability table, using the
   same model and engine identities as the artifact;
4. the save-format conversion, update/restore and local-diagnostics results for
   that artifact; and
5. user-facing operating instructions that describe only capabilities present
   in that artifact.

A design validator, debug build, candidate probe, or successful workflow status
without inspected retained artifacts does not satisfy package evidence gates. A
requested CI run may produce artifacts and provenance for inspection, but alone
does not establish installability, platform support, product acceptance or the
other F38 gates.

## Current boundary

The first runnable interface is a manual text workspace. It performs no
automatic translation. No engine or model is adopted; candidate findings stay
evidence-only in `design/translation_route_audit.md`. Persistence is disabled,
and the v2 text workspace format is an in-memory export/restore path rather than
encrypted saved storage. `README.md` records the validated native CI profiles
and the unobserved physical-device, OEM-launcher, accessibility and
task-switcher behaviour. Development-branch CI builds validation apps. A requested `workflow_dispatch`
on a branch now follows the standard validation jobs with the same unsigned
artifact build and provenance path as a `v*` tag push after tag validation. Both
paths retain CI evidence artifacts, never publish a consumer release; source
changes alone do not prove a hosted run or package. The operator has stated that
no release tag will be published to produce evidence.
The repository has no Linux application runner; the Linux portal probe is an
isolated contract test, not a Linux Kotoha app build, so no Linux artifact or
support claim follows from it.

## Open gates

- **Unsigned artifacts:** requested branch-dispatch CI run `46616763989` on
  publication `4901f0e688f78dc5b56bc414af6696e00a6e1eba87ced62d0174783cc7981dc7`
  and SHA `e3bc5518993a8c47de439a8921e3756f2e30bc92` retained Android, iOS and
  Windows packages with manifests, `SHA256SUMS` and disclosures. The Android APK
  SHA-256 is `fb20c3a408b1623f52d4855ac437fa22ab211b31452f11e39b26f9a46ef67375`
  (52,790,767 bytes), the iOS ZIP is
  `7be3e557b60dd586fdd3fe4d5bfce3746fa70cb356e983de66f41e0e42f0666d`
  (7,132,298 bytes), and the Windows ZIP is
  `23166b9d30890d6665e23eef6c2c650a9e50d6ab5d72077b111508e4e3f05cc8`
  (12,262,095 bytes); each manifest records 90-day CI retention and an
  `unsigned_ci_evidence_only` artifact. The three metadata files agree on hash,
  source revision and disclosure, but the manifests explicitly leave
  installability, platform support and product acceptance unverified. The Mac
  artifact check failed closed at nested `FlutterMacOS.framework`; no Mac package
  was emitted. Its exact log records `CODE_SIGNING_ALLOWED=NO` but not the new
  `CODE_SIGNING_REQUIRED=NO` setting. Commit `23566d5` adds that setting in the
  review-pending snapshot; request a new exact-head run after review/publication
  to inspect the result. Preserve the strict nested checker and do not strip or
  relabel the identified signature. Branch artifacts are CI evidence, not a
  consumer release or acceptance result; `v*` validation remains tag-only and
  no tag is authorized.
- **Android target API:** `android/app/build.gradle.kts` uses
  `flutter.targetSdkVersion` without a local override. First-party sources in
  insights `d330e8945fa9e7871cf54a615389023a` bind the Google Play API 36 floor
  (receipt `6b5170bb`), Flutter's API 36 target default (receipt `2e565d71`) and
  the Flutter 3.47 announcement (receipt `e55a40fd`), so no project override is
  indicated. No release artifact was built or inspected here, so the packaged
  manifest's `targetSdk` remains an artifact-bound check rather than a claim.
- **Dependency and notice closure:** `dart pub deps --json` with Dart 3.13.7
  reports 61 locked package entries outside the Kotoha root: 48 are reachable
  from the 10 main dependency roots (45 hosted packages and 3 SDK packages), and
  13 are reachable only from the 2 dev roots. This is the Dart package graph,
  not proof of source files actually linked or bundled on each target. A prior
  partial scan found recognized license files for all 61 package roots and 27
  distinct license-file hashes; it does not classify full upstream terms and
  exceptions or establish the complete notice set. `lib/main.dart` explicitly
  registers the bundled Unicode Bidi Data and crypto notices, and
  `test/licenses_test.dart` covers those two entries and LicensePage navigation;
  the full generated Flutter/package notice output is not yet inspected. The
  exact native/plugin and platform-runtime source closure, complete terms,
  notice delivery and selected-engine distribution bundle remain unproven under
  `design/specs/dependency_policy.json`. Candidate probes in
  `design/archive/engine_probe.md` and
  `design/translation_route_audit.md` are not selected builds.
- **Capability/acceptance correspondence:** the matrix in
  `design/appendices/acceptance_matrix.md` describes what must be checked; the
  quality/distribution row has no artifact-bound acceptance record.
- **Save, update and restore:** encrypted save/reopen and update/restore are not
  implemented or verified. The existing v2 text-format tests do not substitute
  for persistent-storage evidence.
- **Diagnostics and instructions:** local diagnostics and user-facing operating
  instructions must be checked against the final artifact; current README
  limits are not a release manual.

## Decision

Distribution claims remain fail-closed. These gates can be closed only by a
matching retained artifact, dependency/notice bundle and acceptance record; a
new audit sentence or CI success does not close them by itself.
