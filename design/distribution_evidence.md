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

A design validator, a debug build, an isolated candidate probe, a manually
requested CI run or an evidence-only audit does not satisfy any of these gates.

## Current boundary

The first runnable interface is a manual text workspace. It performs no
automatic translation. No engine or model is adopted; candidate findings stay
evidence-only in `design/translation_route_audit.md`. Persistence is disabled,
and the v2 text workspace format is an in-memory export/restore path rather than
encrypted saved storage. `README.md` records the validated native CI profiles
and the unobserved physical-device, OEM-launcher, accessibility and
task-switcher behaviour. Development-branch CI builds validation apps. A
source-configured tag path is intended to build unsigned evidence artifacts
only after full validation, but no exact release-tag run has produced retained
artifacts yet.
The repository has no Linux application runner; the Linux portal probe is an
isolated contract test, not a Linux Kotoha app build, so no Linux artifact or
support claim follows from it.

## Open gates

- **Unsigned artifacts:** the tag-gated artifact path is in source, but no
  exact tag run has built or retained a package. Verify the hosted Android,
  iOS, macOS and Windows outputs are unsigned, then retain each exact package
  hash, tag, source revision, CI run, retention period and platform disclosure.
  macOS's `CODE_SIGNING_ALLOWED = NO` setting and nested-signature check have
  not yet been exercised on the hosted builder. This build-provenance record
  does not close installability or product acceptance.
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
