# Distribution evidence gates (F38)

This note records the current evidence boundary for design §22's
quality/distribution stage. It is not a release announcement, signing manifest,
bill of materials or product-acceptance result.

## Release evidence required

A consumer distribution claim requires all of the following to be retained and
bound to the same exact artifact: its hash and source revision; applicable
signature and notarisation state; complete selected dependency, source, licence
and notice evidence; an acceptance record matching the documented capabilities
and selected model/engine identities; save-format conversion and update/restore
evidence; and user-facing instructions that match the artifact. CI success,
debug builds, probes and manifest fields alone do not establish installability,
platform support, runtime closure, product acceptance or release readiness.

No developer signing or notarisation identity/credentials exist for any target
platform, and no release tag is authorized. Branch artifacts are unsigned CI
evidence only. Android release APKs require user-supplied signing before
installation; debug builds are validation artifacts. Strict signature and
archive validation stays fail-closed; ad-hoc signatures are not a developer
identity and no ambiguous signature may be stripped or relabelled.

## Latest exact-head CI evidence

Publication `983b4fa14b5153465971ce1928bcac9e377a0007bf933c57cc75bdc2bccfa1c3`
(SHA `c545212923bcab01de0e4a9d26edfeb97bfe2bc4`) completed workflow run
`47146530178`; receipt-bound status is `vcs-read/cc4a90541c53463b8c4e880c5e22deb6`.
Linux portal, Flutter format/analysis/tests, Design contracts, Windows debug,
iOS language-field XCUI, both macOS export-permission checks, unsigned-evidence
planning, and the unsigned Windows artifact succeeded. Android debug, iOS debug
and simulator tests, and the macOS debug/native-export check failed; the
release-tag validation is reported skipped. These are bounded CI outcomes, not
platform acceptance or release evidence.

The complete artifact inventory (`vcs-read/acef5560915547ae956dc96847900690`)
contains one package: the unsigned Windows CI artifact; it lists no Android,
iOS or macOS package. Its manifest, checksum and disclosure
(`vcs-read/8b1ebf166358465da412f5afe77a3b05`,
`vcs-read/682669a8ffa5419ab1cd5b39fbdba7a9`,
`vcs-read/3bf5622e343d477892e565d31e98fb4c`) agree on SHA-256
`8c36dca89c126eb778eb063b70e7663c091775b79e63b62753fcb4bc9e8f2697`, size
12,257,451 bytes, source SHA `c545212923bcab01de0e4a9d26edfeb97bfe2bc4`, run
attempt 1 and 90-day retention. The manifest identifies an unsigned CI-only
x86_64 artifact built on AMD64, with no signing identity; installability is not
verified, platform support and product acceptance are not established, and
notarisation is not applicable. The Windows stage summary
(`vcs-read/ff7a10e408f54560bd5b13099df95e1c`) records all captured stages
successful. Its import summary (`vcs-read/3517bab31797471a80991d8ce6f3d30e`)
identifies a 90,624-byte x64 `kotoha.exe` with SHA-256
`a3fe91bd1b9bedd3d13139e26ce37807bb7591f8e26a97f687462958544989f6`. Direct
imports are not complete runtime closure or installability. The Windows ZIP
was not inspected.

The macOS packaging blocker remains unresolved. Exact run `46819107878` failed
strict nested-signature validation because stock `FlutterMacOS.framework`
retained team/authority metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`).
No signature was stripped, and the alternative unsigned-engine route remains
unverified. Later run `47109455884` emitted no macOS package job
(`vcs-read/0dab5da228874e80bcc2eaa5bdf5b0fb`); inventories for runs
`47132368821` and `47146530178` also list no macOS package
(`vcs-read/3f50ccf2d5ff4ce49763a7f468c9d7f6`,
`vcs-read/acef5560915547ae956dc96847900690`). The current macOS CI stage summary
(`vcs-read/a0a056b7cfc54a4585a82bd6a3cafac4`) reports native Keychain failure
and skipped native export UI. These later results do not retest or clear the
nested-signature blocker.

The Android diagnostic and stage summaries (`vcs-read/c387e9794b814d0bb9cf541e51635a85`,
`vcs-read/d042125d5e534b53bd37b788fa3fd2c8`) report a 4 MiB-bounded available
capture with `classification_basis=failed_task_marker_mismatch`,
`failure_class=unknown`, and retry disabled. The APK build failed; emulator
boot and both instrumentation steps were skipped. Neither the build cause nor
KeyStore behavior is established. The classifier tests deliberately keep
mismatched task markers unknown; this does not identify the hosted failure.

The schema-v4 iOS and macOS Keychain summaries (`vcs-read/c812d768c2014ecd9296290285f067a5`,
`vcs-read/568eae43569c45f39de6389e3407828c`) report failed create-only
round-trips, all eight real operation outcomes `unknown`, and a test-only
expected-failure canary with `marker_canary=unobserved`. The iOS stage summary
(`vcs-read/d6adc05f113a4e84aa6bc01100b22a96`) records successful debug build
and failed native tests; its separate language-field XCUI stage summary
(`vcs-read/68bc7877e9c740979a4d24c3862230d5`) reports success. The macOS stage
summary records failed Keychain tests and skipped native export UI; native
export compilation and the VoiceOver probe succeeded. Both macOS permission
summaries (`vcs-read/87d1809c7fc647a796e4d0e09f0713d6`,
`vcs-read/74bdfa8e6bbb48429747c80d43c24740`) report success. No operation-level
cause is attributed. No raw CI logs, screenshots, linker maps, `.xcresult`
bundles or package ZIPs were inspected.

## Current product limits and open gates

The current user-facing workspace is a manual text-editing flow, not automatic
translation. No model/engine is adopted, and the development README is not a
release manual. The model capability/consent and candidate-source audits remain
open; probe evidence does not establish complete source, runtime or notice
closure. The dependency graph, selected native/plugin source and licensing
terms, and exact notice bundle are not fully established for a release artifact.

Persistence is disabled. The v2 text workspace format is an in-memory
export/restore path, not encrypted saved storage; save/reopen, backup/restore,
format migration and update recovery remain unverified. No retained artifact
has an acceptance record tying its actual capabilities, model/engine identity,
and platform outcomes together. Local diagnostics and user-facing operating
instructions still require artifact-specific validation.

Distribution and platform-support claims remain fail-closed. The unsigned
Windows CI artifact is evidence of one bounded branch build only; neither it
nor the successful design, workflow or feasibility checks close the dependency,
notice, acceptance, persistence, signing, installability or release gates.
