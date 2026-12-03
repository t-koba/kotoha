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

Publication `801c6102e060be480f3e5aac891eb8035497dae00e30b8b1dfce5a9c901c096c`
(SHA `edbceefcfa70415a779ffe0c782d329e4924b095`) completed CI run
`47109455884`; receipt-pinned status is `vcs-read/71665b0bc43f4dfab88cc891711ea94e`.
Design contracts, Flutter format/analysis/tests, the Linux portal probe, Windows
debug build, iOS language-field XCUI, and both macOS export-permission checks
succeeded. Android debug build, iOS native tests, and macOS native Keychain tests
failed; the macOS native export UI test was skipped. The unsigned plan and the
only emitted package check, `CI / Unsigned windows CI artifact`, succeeded. These
checks establish bounded CI results, not platform acceptance or a release.

The Windows manifest, checksum and unsigned disclosure
(`vcs-read/4af84a49882d47ab9e764837929a6d01`,
`vcs-read/d9daf4465acf4c2aacff1da481706762`,
`vcs-read/9d456d8fc3514aadac0cdbe9964c4d8c`) agree on SHA-256
`89f7a1e4760bab2c4499f8fbb045648e65586d2ee3614a6503e4601e4cddd2c2`; the
manifest records size 12,257,450 bytes and binds it to source SHA
`edbceefcfa70415a779ffe0c782d329e4924b095`, run attempt 1, 90-day retention
and builder architecture AMD64. It identifies
`unsigned_ci_evidence_only`, signing identity `none`, installability
`not_verified`, platform support and product acceptance `not_established`, and
notarisation `not_applicable`. The disclosure says installation and execution
outside CI are not verified. The ZIP was not inspected; no consumer-release,
installability or platform-support claim follows.

The Windows stage summary (`vcs-read/4a5c8280e0bc4acea306360c67da9830`) records
all captured stages as successful. Its import summary
(`vcs-read/da75e92ad0b54d29bea44020cd17b3a3`) records an x64 `kotoha.exe`
(90,624 bytes; SHA-256 `3ff8eba84a3f6172c83fe7010035529e9e5a50cda9c4cca67dbc00b60756712c`)
and direct imports; this is not complete runtime closure or installability. The
complete inventory (`vcs-read/7f66b32690d5405086c08f21b9978378`) lists one
Windows package artifact and no Android, iOS or macOS package artifacts.

The Android diagnostic and stage summaries (`vcs-read/86c9ba8a3988415b802a403a518ad4a2`,
`vcs-read/8fc73437dd0f4487a43f8b6c7fe1de75`) report an available 4 MiB-bounded
capture with unclassified basis, `failure_class=unknown`, and retry disabled;
the APK build failed after setup/dependency/cache restore, while emulator and
protected-key instrumentation were skipped. They establish neither build cause
nor Keystore behavior. The iOS and macOS schema-v4 XCTest summaries
(`vcs-read/fc1aff38d04d49198725cb2c8fbbceb6`,
`vcs-read/34aea192cc404c7a9240382779619cd1`) show failed create-only Keychain
round-trips with all eight operation outcomes unknown and `marker_canary=unobserved`;
the actual failure cause remains unknown. iOS debug build succeeded before native
tests failed; macOS native export compilation succeeded, Keychain tests failed,
and the export UI test was skipped. The iOS XCUI stage and both macOS permission
stages succeeded. No raw CI logs, screenshots, linker maps, `.xcresult` bundles or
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
