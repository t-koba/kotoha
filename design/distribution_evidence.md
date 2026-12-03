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

Publication `71344ae3033a2018fcc4ab2ed3a758bdb83e38f7862d8eb07f1211e5a6a8555c`
(published SHA `61c46f4c689da5cbc8421df9f301dc44e7f1a956`, source commit
`fabf2b4d50a68d659624e83a5174af540015d471`, code digest
`3cc4c3fdbfb18e4bf44c5e86df777e6e6353748e7b45ef710110d7716f911502`)
completed CI run `47172759856`. Receipt-bound status
(`vcs-read/766aa2bed4e84ccda504c7687abb9e53.json`) records success for the Linux
portal runtime probe, Design contracts, Flutter format, analysis and tests, iOS
language-field XCUI, Windows debug, the unsigned CI evidence plan and Windows
artifact job, and both macOS export permissions checks (arm64 and x86_64).
Android debug, iOS debug/native tests, and macOS debug/Keychain failed.
Release-tag validation was skipped.

The complete artifact inventory (`vcs-read/aac8fbf8f13a468ba989fc033ae1da3c.json`)
lists one package, an unsigned Windows CI evidence ZIP, and no Android, iOS or
macOS packages. The Windows manifest
(`vcs-read/1165b5ee1a0840be9c8b1160c094bc8a.json`) records an x86_64 package
built on AMD64, with ZIP SHA-256
`1767c7bf2ed982809b0c4c6bc2e96bfe329621309ab324f58c5b237f9eb65294` and size
12,257,450 bytes (run attempt 1, 90-day retention). The disclosure and checksum
sidecars (`vcs-read/a5a4a339f26346128fa25692cdc05840.json` and
`vcs-read/71a44135d80d4a268d5ad91f5ce65102.json`) report the same hash; the
ZIP bytes were not independently verified. The manifest classifies the ZIP as
`unsigned_ci_evidence_only` with signing identity `none`; installability is not
verified, platform support and product acceptance are not established, and
notarisation is not applicable.

The Windows stage summary (`vcs-read/9e34977818bb40af9415378760e6a7ac.json`)
records successful release build, runtime-provider capture and upload, and
tests. The import summary (`vcs-read/ccbe03c3f92e40f6804e43c0bb5e5f9c.json`)
identifies a 90,624-byte x64 `kotoha.exe` with SHA-256
`852d52f4e22a17f66f9d750331a8949800e03431a76d1bbe093b96dad0f97360`. Neither
the import summary nor capture success establishes runtime closure or
installability.

The iOS stage summary (`vcs-read/e168e0cb146d4de48a75f2c92479077c.json`)
records failed native tests after dependencies and the debug build succeeded.
The macOS stage summary (`vcs-read/870a7dbcc2704f70aa7eecc8807b9712.json`)
records a failed Keychain test and skipped native export UI test; native
export compilation and the VoiceOver probe passed. The schema-v4 iOS and
macOS XCTest summaries (`vcs-read/35560df289fc41369667c9dc2748bfbd.json`,
`vcs-read/3591600df85e4939a5a2a73e3dccf548.json`) each record a failed
Keychain create-only round-trip, all eight operation outcomes `unknown`, and
a canary outcome of `expected_failure` with `marker_canary=unobserved`.
No failing operation or cause is established. The Apple matcher/parser
corrections `7b9bdad` and `9d0a0f5` are not in this run and remain unvalidated
on exact hosted CI.

The macOS packaging blocker remains unresolved. Run `46819107878` failed strict
nested-signature validation because stock `FlutterMacOS.framework` retained
team/authority metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`). No
signature was stripped, the alternative unsigned-engine route remains
unverified, and no later package clears the blocker.

The Android stage summary (`vcs-read/eea4e3c3e0ab47bebb3c3999cf0c5cf0.json`)
records a failed APK build after setup, dependencies and cache restore
succeeded. Emulator boot and both instrumentation steps were skipped. The
diagnostic (`vcs-read/99de0884f05d4d41872125b05450ec0b.json`) reports
`failure_class=unknown`, `classification_basis=task_summary_malformed`, a 4 MiB
input bound and `retryable_http_429=false`. Neither the diagnostic nor the
skipped stages establishes the build failure's cause or Keystore behavior.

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
notice, legal clearance, consumer acceptance, persistence, signing,
installability or release gates.
