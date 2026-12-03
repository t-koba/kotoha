# Distribution evidence gates (F38)

This note records the evidence boundary for design §22's quality/distribution
stage and acceptance-matrix item F38. It is a status record, not a release
announcement, signing manifest, bill of materials or acceptance result.

## Rule

No Kotoha build is described as a verified platform package or shipped
translation product until all of the following are retained together. Kotoha
has no developer signing or notarisation identity for this evidence path. The
macOS Xcode project requests ad-hoc code signing (`CODE_SIGN_IDENTITY = "-"`);
that is not a developer identity. The CI artifact route disables Xcode signing
where possible and retains the strict nested-signature check; only signatures
explicitly proven ad hoc and identity-free may be removed, while identified or
ambiguous states fail closed. A signature on an upstream framework does not
mean Kotoha signed the enclosing package. Exact signature and notarisation
state must be recorded; build success alone proves neither installability,
platform support nor release readiness.
The Android artifact check validates the ZIP and rejects JAR signature entries
or any recognized APK Signing Block; malformed recognized blocks or unreadable
ZIP/signature structures fail rather than being treated as evidence of absence.
Android release APKs require user-supplied signing before installation; debug
builds are validation artifacts only.
The macOS unsigned-artifact path also emits bounded JSON outcomes for its
signature-cleanup and strict-verification steps: fixed result/category codes and
a capped removal count only, with no bundle paths or signing metadata. CI is
configured to retain any reports produced even when packaging fails; these are
diagnostic sidecars, not package acceptance or a relaxation of the fail-closed
signature gate.

1. the exact unsigned artifact, its hash and source revision, with a plain
   disclosure of the verified signature state and applicable notarisation
   state; Kotoha has no developer signing or notarisation identity or
   credentials for any target platform, and none will be obtained;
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
task-switcher behaviour. Development-branch CI builds validation apps. A
manually requested branch run schedules an unsigned-artifact job per eligible
target: shared checks (`design-contracts`, `flutter-tests`, and
`linux-portal-runtime-probe`) must pass, as must that target's checks (Android;
iOS plus iOS XCUI; macOS plus both architecture variants of macOS export
permissions; or Windows). Branch provenance records only the successful checks
required for that target. Other platform results are omitted, so a branch
artifact does not attest that the full matrix passed. Unsigned artifact names
and schema-version-3 manifests bind the package to its validated positive CI
run attempt; a rerun identity does not imply that prerequisite jobs reran. A
`v*` tag push retains the full gate: all shared and platform checks plus
release-tag validation must succeed, and tag provenance records that full set.
Both routes retain unsigned CI evidence only and never publish a consumer
release; source changes or workflow success alone do not prove a hosted artifact
or package readiness. The
operator has stated that no release tag will be published to produce evidence.
The repository has no Linux application runner; the Linux portal probe is an
isolated contract test, not a Linux Kotoha app build, so no Linux artifact or
support claim follows from it.

## Open gates

- **Unsigned artifacts:** The latest completed exact branch CI run
  `47083657166` on publication
  `953ea6f1a313bc8bed78a658b8ff207222a6556c465a82065e6389d4930b2037` / SHA
  `15bcdbaedd120cac1bf121a178e9a8f073321f84` completed. Receipt-pinned status
  (`vcs-read/03a6ea445f0e415a91b055cb21db48b2`) records design contracts,
  Flutter format/analysis/tests, the Linux portal probe, Windows debug, and
  both macOS export-permissions checks as passing; Android debug, iOS debug and
  simulator tests, macOS debug/native export UI, and iOS language-field XCUI
  failed. Release-tag validation was skipped. No failure cause follows from
  those statuses. The Android stage summary (`vcs-read/890d77c43f5743efafc9927b9197cc78`)
  reports build failure after setup and skipped emulator/protected-key
  instrumentation. The iOS and macOS XCTest summaries
  (`vcs-read/007b21e0a2024222be1b06394348a60c`,
  `vcs-read/e6efba0bd02744ed82815fcaf6e3a3b1`) report Keychain round-trip
  failure with all eight operation outcomes `unknown`; the unexpected-results
  check passed. The iOS stage summary (`vcs-read/f215c3b72c964b1ca97899b8a7dcbb32`)
  reports other listed native cases passed, while its XCUI stage summary
  (`vcs-read/78fccc06458d46b7b291adc16e2f848c`) reports runtime failure. The
  macOS stage summary (`vcs-read/9f8e525842544e61881c7a9f2488728b`) reports
  export UI skipped. These bounded records do not attribute the Keychain
  failure to an operation or establish its cause.

  The Windows stage summary (`vcs-read/9126c83f903f499f8e0745eb0bcf5aa8`)
  reports release-build and runtime-provider-capture success. Its import
  sidecar (`vcs-read/d7c90705f27a4b4ab74cc5d0c6ea9b50`) records a
  `kotoha.exe` hash `8b7ac9aaad54c4e0b839341d6c87141f20751f844a827d79ffb655cbbbcefc89`,
  size 90,624 bytes, and direct PE imports only. The bounded runtime report
  (`vcs-read/33ae8bf55c4b4c58955d2da3768390aa`) observes 42 loader-resolved
  providers at a debug initial breakpoint; it excludes model-fixture reads,
  copied DLLs, Windows 11 behavior, and redistribution/licensing approval, so
  it is not complete runtime closure.

  The unsigned Windows job's manifest, `SHA256SUMS` and disclosure
  (`vcs-read/dd6673e5f1a145b39cf774d5ebee043a`,
  `vcs-read/2e6efaa70ef0496299621f738a72a27039ac6c9b73ac826c028c8e5764f80cd4`,
  `vcs-read/e82716525fe6446e917a4c8cb7c14276`) agree on package SHA-256
  `f91fecc3b9200d2ac9681f738a72a27039ac6c9b73ac826c028c8e5764f80cd4` and
  size 12,257,448 bytes. The manifest binds it to source SHA
  `15bcdbaedd120cac1bf121a178e9a8f073321f84`, run attempt 1, and 90-day
  retention; it marks `unsigned_ci_evidence_only`, signing identity `none`,
  installability `not_verified`, platform support and product acceptance
  `not_established`, and notarisation `not_applicable`. Its validation set
  contains only design contracts, Flutter tests, Linux portal probe and Windows
  checks; it does not attest to Android, iOS or macOS. The complete artifact
  inventory (`vcs-read/d05c8bb6c43d4357824d1eeacdc65646`) lists only the Windows
  package and sidecars; no Android, iOS or macOS package sidecars were retained
  for this run. The ZIP was not inspected; no installability, runtime-closure or
  acceptance claim follows.
  Exact prior branch run `46630025853` on
  publication `3d0248539e455833a9009832b8d0a800d3de55e8e9f1f1ddf75ff743ae8aaf81`
  and SHA `4493ced6a0b9d1da012aacd38e7d502e38f516b8` retained Android, iOS and
  Windows packages with manifests, `SHA256SUMS` and disclosures. The Android
  APK SHA-256 is
  `fb20c3a408b1623f52d4855ac437fa22ab211b31452f11e39b26f9a46ef67375`
  (52,790,767 bytes), the iOS ZIP is
  `ec88fc1fe80f586ee40a7fe50ed3ad76cd1ccf8822efc375252ed6de8cc7b6ac`
  (7,132,298 bytes), and the Windows ZIP is
  `0ceced20f3a700fb87e61a9a3af2a23a539655b0a8701267d560eb88c226d28a`
  (12,262,096 bytes). For each platform, the manifest records the artifact
  hash and source revision, 90-day retention, `unsigned_ci_evidence_only` and
  structured installability, support and acceptance statuses. `SHA256SUMS`
  contains only `<hash>  <filename>`; the disclosure repeats the source
  ref/revision and artifact hash, an unsigned/no-release/no-acceptance statement
  and platform-specific limitations, but not retention or `artifact_kind`. I
  inspected the three retained text sidecars for each platform on this SHA: the
  manifest, checksum and disclosure agree on the hash, while only the manifest
  and disclosure identify the source revision. The APK and ZIP bytes themselves
  were not inspected; the manifest leaves installability, support and product
  acceptance unverified. The latest completed exact branch CI run
  `46819107878` on publication
  `5f400fc1ac7a2bdf3e05a4f45b0c8e981e3fd0b5945d0d05482a968259478e41` and SHA
  `bc9211a82c053addedd5460612f0cbe8458b880b` passed the macOS debug build, but
  `CI / Unsigned macos CI artifact` (job `143255519929`) again failed at nested
  `FlutterMacOS.framework` (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`). Its safe
  diagnostic reports `signature_field=unreported`, `signature_size=reported`,
  `team_identity=present` and `authority_metadata=present`; the strict cleaner
  emitted no Mac package and performed no signature removal or relabeling. This
  repeats the prior exact failure in run `46657709602` on publication
  `9f167d5500e0db2fc4b0877ac588530d831c8b6ab6e9078451cf03dd69a8ba0f` / SHA
  `b6c142b65ab02e7f065981e0cdb4dac761d3953a` (job `142689358741`). The packaging
  step sets both `FLUTTER_XCODE_CODE_SIGNING_ALLOWED=NO` and
  `FLUTTER_XCODE_CODE_SIGNING_REQUIRED=NO`.
  Flutter 3.47.9's tagged
  [macOS build target](https://github.com/flutter/flutter/blob/3.47.9/packages/flutter_tools/lib/src/build_system/targets/macos.dart)
  copies the prebuilt engine framework, while its tagged
  [Xcode backend](https://github.com/flutter/flutter/blob/3.47.9/packages/flutter_tools/bin/xcode_backend.dart)
  signs embedded macOS frameworks only when an expanded identity is present
  and `CODE_SIGNING_REQUIRED != NO`; disabling embed signing does not prove the
  copied framework is unsigned. Flutter 3.47.9 exposes the documented
  `--local-engine`/`--local-engine-host` developer hook (tooling README receipt
  `f49014e8ab8a37a95e9ccb08e7760ed9900831ed3d01ad8e3ba19df816f6e4df`, SHA-256
  `14d524109b1b29d3321d6bfc53cbc178aa67194bc0a06fe67400e7522a2a5171`); its
  pinned artifact manager routes `FlutterMacOS.framework` to the local engine's
  output directory (receipt `13cd560b8b39d54f3a64fdf36cb69dd97357c62d546d2ff099ba5266a9fcde44`,
  SHA-256 `82dbfed8548965ebfc3c2d96947b83d244aa74cb2dbb048cab6f173e59dad399`),
  while the macOS build target copies that artifact (receipt
  `e36cf350a9f3d607d28d2997787ac29ca990595ba1874913e5e9462ea195dfff`, SHA-256
  `6df1b8f58d2625028b31ef549bc57b7ca279c7a48959006c1f8abac73a719746`). This
  is an official customization hook, not a no-codesign switch for the signed
  stock framework. Flutter 3.47.9's `engine.version` pins revision
  `89c39edfdfae2949f6806e4a315c0c08522238b7` (receipt
  `b2ee93ae671c54a50cf6f94eadf53e55b41ca3bb6d7a5aaaf284a839d1acb188`, SHA-256
  `baa7fb8bf22221a96dd53bda2615b95049b2fbe59bdbe4e0c6b6c6af98c3a8d9`). The
  reviewed current upstream engine instructions (main, not that pinned revision;
  receipt `552c5a6112cf8dc03d87993796bf869732ec0ec014115fd5e4ecbf3bb75ac38f`,
  SHA-256 `dc66adb824759666bcbdf1ca5a30d0819a3202d48c5c23be2770e65b9c5c9afb`)
  describe a source checkout, `gclient sync`, GN and Ninja builds; its code-signing
  document (receipt `005447e8f2ddb780e38664e7a0fb89558680cc140e2c258d2303f0e78faf03b9`,
  SHA-256 `c3da3d6b81ece67a7bfc7ebe8990ba74c9502409000cd115e5f66512f2aa810e`)
  places release signing in a separate recipe after engine artifacts are built.
  This makes a custom-engine build a plausible but high-cost route, not proof
  that the pinned build emits a genuinely unsigned framework: no custom engine
  was built, and its signature state and end-to-end app output remain unverified.
  No low-complexity safe path is established; keep the Mac artifact unavailable
  and do not strip or relabel identified or ambiguous signatures.
  Release-tag validation was skipped; no tag is authorized. Branch artifacts
  remain CI evidence, not consumer releases or acceptance results.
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
  exceptions or establish the complete notice set. `lib/main.dart` retains the
  custom Unicode Bidi notice but no longer manually registers or bundles
  `crypto`; `test/licenses_test.dart` checks the generated `crypto` notice in
  `NOTICES.Z` and keeps the separate Unicode LicensePage assertions. Flutter
  source and a local generated test bundle confirm this path includes the
  package notice, but exact retained distribution-artifact notice bytes remain
  uninspected. The exact native/plugin and platform-runtime source closure,
  complete terms, notice delivery and selected-engine distribution bundle
  remain unproven under `design/specs/dependency_policy.json`. Candidate probes in
  `design/archive/engine_probe.md` and
  `design/translation_route_audit.md` are not selected builds.
- **Capability/acceptance correspondence:** `README.md` is explicitly a
  development-build guide, not release documentation. It describes the current
  manual text workspace; text/Markdown import; copy; desktop export of one
  translation as UTF-8 and v2 workspace-file export; v2 file restore;
  JSON-string editing; and Android-only, session-only model-package review. It
  also disclaims automatic translation, model
  installation/runtime adoption, durable drafts, and release readiness. The
  matching implementation and tests (`lib/main.dart`,
  `test/text_workspace_test.dart`, `test/workspace_export_test.dart`,
  `test/workspace_restore_test.dart`, and `test/structured_json_panel_test.dart`)
  cover manual-field/copy behaviour, workspace export/restore, and JSON editing;
  the exact published CI run `47083657166` on publication
  `953ea6f1a313bc8bed78a658b8ff207222a6556c465a82065e6389d4930b2037` / SHA
  `15bcdbaedd120cac1bf121a178e9a8f073321f84` passed its `CI / Flutter format,
  analysis, and tests` check (`vcs-read/03a6ea445f0e415a91b055cb21db48b2`).
  This is source/test evidence for the development workspace, not F38 acceptance:
  manual entry is not F01 automatic translation, file import is not F02 OS
  share intake, v2 file restore is not F24 persistent-library recovery, and
  term review is not F32 model adoption or license approval. No
  retained artifact has an acceptance record tying its actual capabilities,
  engine/model identity, and platform outcomes together; the design validator
  checks matrix structure and traceability, not feature execution. Artifact-bound
  acceptance remains open.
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
