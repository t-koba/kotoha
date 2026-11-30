# Distribution evidence gates (F38)

This note records the evidence boundary for design §22's quality/distribution
stage and acceptance-matrix item F38. It is a status record, not a release
announcement, signing manifest, bill of materials or acceptance result.

## Rule

No Kotoha build is described as a verified platform package or shipped
translation product until all of the following are retained together. Kotoha
will not produce signed or notarised artifacts: the operator holds no Android
release keystore, Apple signing/notarisation identity or Windows code-signing
certificate, so every build must be described as unsigned, no signing claim may
be made, and an unsigned release artifact must not be assumed installable on
every platform. Android release APKs require user-supplied signing before
installation; debug builds are validation artifacts only.

1. the exact unsigned artifact, its hash, source revision and a user-facing
   disclosure that it is unsigned and not notarised; no signing identity or
   credentials exist for any target platform, and none will be obtained;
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
task-switcher behaviour. CI builds validation apps, not signed release
artifacts.

## Open gates

- **Unsigned artifacts:** no signing identity exists, so no signed or notarised
  artifact can be retained. The remaining gate is an exact artifact hash and
  source revision paired with a plain user-facing unsigned-build disclosure;
  absence of a signature is not itself a defect once disclosed.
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
