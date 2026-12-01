# Distribution evidence gates (F38)

This note records the evidence boundary for design §22's quality/distribution
stage and acceptance-matrix item F38. It is a status record, not a release
announcement, signing manifest, bill of materials or acceptance result.

## Rule

No Kotoha build is described as a verified platform package or shipped
translation product until all of the following are retained together. No
platform signing or notarisation identity is available. The macOS Xcode project
currently requests ad-hoc code signing (`CODE_SIGN_IDENTITY = "-"`); that is not
a developer identity and must not be described as one. The tag artifact path
disables signing and checks the produced bundles, failing closed if signatures
remain. Exact signature and notarisation state must be recorded; build success
alone proves neither installability, platform support nor release readiness.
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

- **Unsigned artifacts:** source now permits a requested branch CI run to build
  and retain unsigned evidence artifacts after the standard validation jobs; the
  `v*` tag path still requires version and `main`-ancestry validation. No run of
  the untagged artifact route has yet retained packages. Request it at a reviewed
  and published commit, then inspect the Android, iOS, macOS and Windows outputs
  for unsigned state, exact hash, source ref/revision, CI run, retention and
  disclosure. macOS's `CODE_SIGNING_ALLOWED = NO` and nested-signature check
  also need hosted artifact inspection. A branch artifact is CI evidence, not a
  consumer release or acceptance result; no tag is authorized.
- **Android target API:** `android/app/build.gradle.kts` uses
  `flutter.targetSdkVersion` without a local override. First-party sources in
  insights `d330e8945fa9e7871cf54a615389023a` bind the Google Play API 36 floor
  (receipt `6b5170bb`), Flutter's API 36 target default (receipt `2e565d71`) and
  the Flutter 3.47 announcement (receipt `e55a40fd`), so no project override is
  indicated. No release artifact was built or inspected here, so the packaged
  manifest's `targetSdk` remains an artifact-bound check rather than a claim.
- **Dependency and notice closure:** `design/specs/dependency_policy.json`
  defines acceptable and excluded code licences, but the exact linked-source
  list, complete notice set and distribution bundle for a selected engine are
  not proven. Candidate probes in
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
