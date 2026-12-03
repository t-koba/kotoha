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

## Latest exact branch evidence

Publication `b3f8699a0a4e1ca8add51f68ce341fdf228c23dc841979a97c1d9817a2d1d360`
(SHA `f03d207b03e22fe9ec6f732b69da8f6cdcb1b58e`) completed CI run
`47118930023`; receipt-pinned status is `vcs-read/3cfd7eb6c8cd45e4948cfb149e70062d`.
Flutter format/analysis/tests, Design contracts, Linux portal, Windows debug,
iOS language-field XCUI, both macOS export-permission checks, the unsigned plan,
and the unsigned Windows artifact succeeded. Android debug build, iOS native
tests, and macOS native Keychain tests failed; the macOS native export UI test
was skipped. Release-tag validation was skipped. These are bounded CI results,
not platform acceptance or release evidence.

The only emitted package is the unsigned Windows CI artifact. Its manifest,
checksum and disclosure (`vcs-read/77590be638b6469791b532e894670f48`,
`vcs-read/d050f28507db4bef8ccec0b0ac38ab1c`,
`vcs-read/0446e6bb333043ce9f6d31c9d03476b7`) agree on SHA-256
`3083cce6e214d370f4f7e47be8f0aca01a362fc58b8e69fc436360d545e3df26`, size
12,257,449 bytes, source SHA `f03d207b03e22fe9ec6f732b69da8f6cdcb1b58e`, run
attempt 1 and 90-day retention. The manifest
identifies an unsigned CI-only x86_64 artifact built on AMD64, with no signing
identity; installability is not verified, platform support and product
acceptance are not established, and notarisation is not applicable. The
Windows stage summary (`vcs-read/2d26faad78fa4da68ae0363a674752f2`) records all
captured stages successful; its import summary (`vcs-read/4e748d4b1d3f45658ec6451f2cecc820`)
identifies a 90,624-byte x64 `kotoha.exe` with SHA-256
`c60ee9cfb9e31592b3aac4cc4a04ead254198bc7667940fe9f7b32ee933cb456`. Direct
imports are not complete runtime closure or installability. The inventory
(`vcs-read/5d80ead9fa7642efa6a68ab8216e9cc6`) lists no Android, iOS or macOS
package artifact; the Windows ZIP was not inspected.

A prior macOS package attempt, run `46819107878`, failed strict nested-signature
validation because the stock `FlutterMacOS.framework` retained team/authority
metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`). No signature was stripped,
and the alternative unsigned-engine route remains unverified. Later run
`47109455884` emitted no macOS package job (`vcs-read/0dab5da228874e80bcc2eaa5bdf5b0fb`),
and the current inventory still contains no macOS package; neither retests nor
clears this blocker.

The Android diagnostic and stage summaries (`vcs-read/1116264ba7a74c95b0f0b683c2a037db`,
`vcs-read/d471b9cd31e04f2389db13e52bb49f29`) report a 4 MiB-bounded available
capture with `classification_basis=task_summary_mismatch`,
`failure_class=unknown`, and retry disabled. APK build failed after setup,
dependency and cache-restore stages; emulator and protected-key instrumentation
were skipped. No build cause or KeyStore behavior is established.

The schema-v4 iOS and macOS Keychain summaries (`vcs-read/d71f44111a1b4053b81d610b2fb1a067`,
`vcs-read/f1fd6bf61c2e43b88a99aa928f3e407a`) report failed create-only
round-trips, all eight real operation outcomes `unknown`, and a test-only
expected-failure canary with `marker_canary=unobserved`. The iOS stage summary
(`vcs-read/159eb59d69ee4f4ab94a24c0a193e712`) records successful setup/build
and failed native tests; the macOS summary (`vcs-read/9c6ce40dd0ce411a93ddcd9fd167a926`)
records successful native export compilation, failed Keychain tests and skipped
export UI test. The iOS XCUI stage and both macOS permission stages succeeded
(`vcs-read/8071bcba500c426395b2dd5d1b3ea959`,
`vcs-read/14a3a1e05e02452f852a045ebeb22b15`,
`vcs-read/005a83fa8bd4428c938d322198ac2b3e`). No operation-level cause is
attributed. No raw CI logs, screenshots, linker maps, `.xcresult` bundles or
package ZIPs were inspected.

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
