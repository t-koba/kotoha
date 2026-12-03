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

Publication `0d1416b06a8e916a0e1e55129a59cc9899b54b98802b42b69242438f81a22036`
(SHA `e2319b25b488c5da7f537a2cab487b0f852dc4a7`) completed CI run
`47099203322`. Receipt-pinned status (`vcs-read/1e12e1285a454367977b75f68297af74`)
records Design contracts, Flutter format/analysis/tests, Linux portal probe,
Windows debug, iOS language-field XCUI, and both macOS export-permission checks
as successful. Android debug, iOS debug/simulator tests, and macOS debug/native
export UI failed; release-tag validation was skipped. The unsigned-plan check
succeeded, and the only emitted package check was `CI / Unsigned windows CI
artifact` (run `144239678942`); it succeeded. The plan result and exact check
inventory establish one Windows CI artifact, not an all-platform package
matrix.

The Windows artifact's manifest, checksum and unsigned disclosure
(`vcs-read/ca55385639f04875ab25ebbc173ee9e6`,
`vcs-read/5131e0c10c3b443c92e1d33f127b8e08`,
`vcs-read/79916410d7ad4edbba0a162be294e071`) agree on SHA-256
`eae99a35e52ac979c76996e9fa03b96adb8d86f07ebf551f1c66300e220ff29d` and size
12,257,448 bytes. The manifest binds the package to source revision
`e2319b25b488c5da7f537a2cab487b0f852dc4a7`, run attempt 1 and 90-day
retention; it states `unsigned_ci_evidence_only`, signing identity `none`,
installability `not_verified`, platform support and product acceptance
`not_established`, and notarisation `not_applicable`. The disclosure says
installation and execution outside CI are not verified. The ZIP was not
inspected and no consumer-release claim follows.

The Windows stage sidecar (`vcs-read/ed8e864bce8c4d8d96467003207359f5`) records
successful build and import-capture stages. Its import summary
(`vcs-read/c711e3ed8c9d485cbca734ff8986271f`) records an x64 `kotoha.exe` hash
and direct imports; this is not a complete runtime-closure, installability or
platform-support result. The complete artifact inventory
(`vcs-read/88712007f9494781bdc2456a838b9cc7`) lists the Windows package only;
no Android, iOS or macOS package sidecars were retained for this run.

The Android build sidecars (`vcs-read/a7b100a43db94fc698eecfcc54b55b79`,
`vcs-read/19e5e0807a004455a1b6bc8efa48809f`) report build failure with
`failure_class=unknown`; setup, dependency resolution and cache restore
succeeded, while emulator and protected-key instrumentation were skipped.
They do not establish the build cause or Keystore behavior. The iOS and macOS
XCTest summaries (`vcs-read/50f4b7bc89084e11babe5215eddd43db`,
`vcs-read/b49c7125d1594bb3976caf2a7b9e2239`) report a failed Keychain
round-trip, all eight operation outcomes unknown, and `marker_canary=unobserved`.
The actual Keychain failure cause remains unknown. No raw CI logs, screenshots,
linker maps, `.xcresult` bundles or package ZIPs were inspected.

The separate Windows x64 and Android API-35 x86_64 engine feasibility probes
succeeded on this SHA. They establish bounded probe results only—not packaged
source identity, complete runtime closure, licensing/redistribution rights,
platform support, engine adoption or product acceptance.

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
