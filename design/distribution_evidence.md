# Distribution policy and evidence (F38)

This note defines the gates between development CI and a user-facing release. It
is evidence policy, not a release announcement, bill of materials, or claim of
product acceptance.

## Release policy

Kotoha may publish an explicitly unsigned release; Kotoha-controlled publisher
signing or notarisation credentials are not prerequisites. An unsigned release
must say that it is unsigned, identify any OS-enforced signing needed to install
it, and provide target-specific install and launch instructions that have been
verified with that release. Never claim publisher identity, normal launch,
installability, platform support, or acceptance from a signature field, build,
manifest, or CI result alone. If a signature or notarisation is claimed, verify
it independently against the exact artifact and identify exactly what was
verified.

This policy does not promote current CI outputs to releases. `tools/release_artifacts.py`
currently labels every generated output `unsigned_ci_evidence_only`, says it is
not a consumer release, and marks installability `not_verified`, platform
support and product acceptance `not_established`. A tag-triggered build has the
same boundary. Until a separately identified release artifact and user-facing
instructions meet the gates below, those outputs remain CI evidence only.

## Exact tag, source, and artifact checks

For each proposed release and each target platform, retain a checkable record
that all of the following match:

1. **Tag to source.** The tag is exactly `v<version>`, resolves to one full Git
   commit on `main`, and `<version>` matches `pubspec.yaml` after removing only
   its build-metadata suffix. The tag event's full source SHA must equal the
   resolved tag commit; record the ref, tag, and commit. A tag name or a
   successful tag-validation job without this equality is insufficient.
2. **Source to CI.** CI checked out that exact commit and tag ref. The release
   validation job and the required shared and platform validation jobs all
   passed on that same SHA. The current tag policy requires `design-contracts`,
   `flutter-tests`, `linux-portal-runtime-probe`, `release-tag`, and the
   applicable platform checks in `tools/release_artifacts.py` (including iOS
   language-field XCUI and macOS export-permission checks where required).
   A skipped, missing, or differently pinned check is not a pass.
3. **CI to release bytes.** A release must have its own manifest, not the
   current CI-only manifest. The manifest binds the exact tag ref, source SHA,
   CI run and attempt, platform, architecture, filename, byte size, and SHA-256.
   Recompute SHA-256 and size from the exact distributed file; confirm
   `SHA256SUMS` and the user disclosure agree. An archive inventory or other
   evidence is required for any claim about included files or runtime
   dependencies; the outer archive hash alone says nothing about its contents.
4. **Release to user.** Installation, first launch, and the advertised
   user-facing workflows must be tested for the exact artifact on each claimed
   target, and the published instructions must match that tested procedure.
   Capability/acceptance results must identify the shipped capabilities and
   models/engines. A skipped VoiceOver, native-panel, Keychain, or other test
   establishes no behavior for that feature; it blocks claims about the
   untested behavior, not an otherwise unrelated unsigned artifact.

The current pipeline does not yet produce a distinct unsigned-release artifact;
therefore passing these checks is a future release condition, not a claim that
there is a presently releasable package. Android installation also requires an
APK signed with a key; if user-controlled signing is the route, that step and
its consequences must be documented and verified rather than called
Kotoha-publisher signing.

## Independent release gates

Exact source and bytes are necessary, not sufficient. Keep these gates separate
and closed until evidence is tied to the same release artifact:

- Complete dependency, generated-code, plugin, helper, and runtime inventory;
  source identity and digest; applicable licence terms, notices, and permission
  to distribute. A selected notice test or a clean dependency restore is not a
  complete distribution audit.
- Actual package/runtime membership and any required platform dependencies.
  Candidate engines and models are not adopted; source-level or feasibility
  probes do not establish product inclusion, runtime closure, origin, or rights.
- Product capabilities and acceptance, including language routes, model/engine
  identity, and verified user outcomes. The current workspace is manual text
  editing, not automatic translation; model assets remain separately
  user-managed.
- Saved-format conversion, encrypted persistence, update/restore recovery,
  diagnostics, and release instructions. The current v2 export/restore path is
  in-memory; saved-storage, migration, backup/restore, and update recovery are
  not verified.

For the existing candidate-engine evidence and unresolved source/licence
questions, see [translation-route audit](translation_route_audit.md),
[model catalogue audit](model_catalogue_audit.md),
[dependency policy](specs/dependency_policy.json), and the
[archived engine-probe audit](archive/engine_probe.md). Those records do not
prove bytes or licences are present in a Kotoha release.

## Latest exact CI checkpoint

On publication `227d4305be4003ef34677823df454685c257023c7b188e0bde01d134ecea6d0c`,
source SHA `3ba6b664886be68d61547291c4a5f1da4924863e`, CI run `48842531146`, the
branch ref was `refs/heads/mizu`; release-tag validation was skipped. Exact
status (`vcs-read/88260ab24fb745d6bdcd086b906d52ff`) records the shared design,
Flutter, Linux, iOS, macOS, and Windows checks passed; Android debug build
failed. The CI log (`vcs-read/9a55cd72b00541ebb8627d5a3267224a`) shows the cause:
`:app:compileDebugAndroidTestJavaWithJavac` failed in
`ModelPackageTest.java` because `Os.open` returns `FileDescriptor` but the test
assigns it to `int`, then passes that `int` to `Os.close`, which expects a
`FileDescriptor`. This is an Android instrumentation-test compilation defect,
not evidence of test-case failures or missing Android runtime behavior; the
fixed instrumentation summaries report `results_root_missing` with zero cases
(`vcs-read/6552e5b1f9e545a3bb6dd0bf3fa2a396`,
`vcs-read/143f77d774164ad99cf26ee45e25f984`). On that run the Gradle helper
reported only a non-retryable, non-429 failure. Its current schema-v2 summary
now emits `android_test_java_file_descriptor_mismatch` for this complete,
exact compiler-failure shape; raw diagnostics remain available when needed.
That classification does not turn the failed build into passing instrumentation.
The FIFO test now uses the `FileDescriptor` returned by `Os.open` when calling
`Os.close` (commit `d7634a6`). This sandbox has no Android SDK or Gradle cache,
so compilation could not be repeated locally; the corrected source still needs
a new exact Android CI result before instrumentation can be counted as passing.

The same run produced iOS, macOS, and Windows manifests, all bound to the branch
SHA and explicitly `unsigned_ci_evidence_only`. For example, the macOS manifest
records SHA-256 `eefe88f5a5a2432fbe9b5cb2e0b206a84be7f9ba67cda6a492a2c99176ffba0a`,
size 18,412,631, `unsigned`, `not_notarized`, and unverified launch/support/
acceptance (`vcs-read/b1d1154b97e147adbb948785ba956bc7`). The iOS and Windows
manifests make the same CI-only distinction (`vcs-read/82d4c4e1bed24938b64154d36ff2dcaf`,
`vcs-read/0a48c893d0b841fc96c9df7de37e389c`). These are not consumer releases.

On macOS, the native export UI test was skipped and the Keychain summary reports
`missing_entitlement` (creation cases skipped); those results establish no
native-panel or successful Keychain-create behavior
(`vcs-read/16dd75b2ce1545f780643d30c4be794f`,
`vcs-read/3438890f30914179b86857ffef6e89b6`). They do not make signing or
VoiceOver availability a universal prerequisite for an unsigned release, and
they do not satisfy the corresponding accessibility, export, or Keychain
acceptance gates.
