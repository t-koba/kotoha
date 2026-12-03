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

Publication `b6e9b5626103b5d65f9ec1ec4780e07e53507e26c4fe946ce4c82d3f836958a7`
(SHA `f02b76a794ec8455c03980a3e2b2fe0588021b33`) completed CI run `47155857690`.
Receipt-bound status (`vcs-read/bb631a57982749ac947b34486f716534.json`) records
success for Design contracts, the Linux portal runtime probe, Flutter format,
analysis and tests, Windows debug, the unsigned artifact plan and the unsigned
Windows artifact job. The iOS language-field XCUI check and both macOS export
permissions checks (arm64 and x86_64) passed. The iOS debug job, the macOS
debug job and the Android debug job failed. Release-tag validation was skipped.

The complete artifact inventory (`vcs-read/ae232333469442cbaa67bc207d9c6250.json`)
contains only one package, the unsigned Windows CI artifact; no Android, iOS or
macOS package is listed. The Windows manifest
(`vcs-read/6591ce678d514ecbb3cd62999d5ba278.json`) records an x86_64 package
built on AMD64, with ZIP SHA-256
`1bffdb870ce68f643afa7a32c583368edfa3b851baba2b93eb1e10c0ac9b878f` and size
12,257,451 bytes (run attempt 1, 90-day retention). It is
`unsigned_ci_evidence_only` with no signing identity; installability is not
verified, platform support and product acceptance are not established, and
notarisation is not applicable. The Windows stage summary
(`vcs-read/b605ec16f1a64dc8bf25cd895b3c030c.json`) records success for the job
and all captured stages. The import summary
(`vcs-read/431389948d3149749418fc6cc397d643.json`) identifies a 90,624-byte x64
`kotoha.exe` with SHA-256
`01b2eda9499f314ad4f8e5264767d4c2dba8e50739d67e8c01d71890f2356a97`.
The import list does not establish runtime closure or installability.

The schema-v4 iOS and macOS XCTest summaries
(`vcs-read/b9730d06aff14a57a24b5edd84f982c8.json`,
`vcs-read/e2ac9c27b90b484da2ac1ee4117dc58e.json`) each record a failed
Keychain create-only round-trip, all eight operation outcomes `unknown`, and
an expected-failure canary with `marker_canary=unobserved`. No operation-level
cause is established. The iOS stage summary
(`vcs-read/24ca496bc18e413699dec01f8d82eed1.json`) records failed native tests
after dependencies and the debug build succeeded. The macOS stage summary
(`vcs-read/787f3550a1b8450d8ec90ed96960eb69.json`) records a failed Keychain
test and skipped native export UI test; native export compilation and the
VoiceOver probe passed.

The macOS packaging blocker remains unresolved. Run `46819107878` failed strict
nested-signature validation because stock `FlutterMacOS.framework` retained
team/authority metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`). No
signature was stripped, the alternative unsigned-engine route remains
unverified, and no later package clears the blocker.

The Android stage summary (`vcs-read/3ccee56bf859462c8f440c4cf6396072.json`)
records a failed APK build; emulator boot and both instrumentation steps were
skipped. The diagnostic (`vcs-read/c45c38e7e35c43d7aa0e206877a1d953.json`)
reports `failure_class=unknown`, `classification_basis=failed_task_marker_mismatch`,
a 4 MiB input bound and no retry. This sidecar predates the newer parser commits
and does not explain the build failure or establish Keystore behavior.

No logs, screenshots, package ZIPs, `.xcresult` bundles or runtime-provider
files were inspected.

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
