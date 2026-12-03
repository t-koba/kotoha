# Distribution evidence gates (F38)

This note records the current evidence boundary for design §22's quality and
distribution stage. It is not a release announcement, signing manifest, bill of
materials or product-acceptance result.

## Release evidence required

A consumer distribution claim requires evidence bound to the same exact
artifact: its hash and source revision; applicable signature and notarisation
state; complete selected dependency, source, licence and notice evidence; an
acceptance record matching documented capabilities and selected model/engine
identities; save-format conversion and update/restore evidence; and
user-facing instructions matching the artifact. CI success, debug builds,
probes and manifest fields alone do not establish installability, platform
support, runtime closure, product acceptance or release readiness.

No developer signing or notarisation identity/credentials exist for any target
platform, and no release tag is authorized. Branch artifacts are unsigned CI
evidence only. Android release APKs require user-supplied signing before
installation; debug builds are validation artifacts. Strict signature and
archive validation remains fail-closed; ad-hoc signatures are not a developer
identity and no ambiguous signature may be stripped or relabelled.

## Latest exact-head CI evidence

Publication `4c241c3f0e7ef0a60e763325ec3476d2acdf9f5c0f88415841432cd60705fb63`
(published SHA `368b21ac8718044a92116f6e969cfe31dbf80df6`, source commit
`b3ee10d8abaf926ea02d657a321a0dd73848d5ba`, code digest
`5a95da7bd41a71daaec5dc11e1f358c2e897c4747ed7ef7195c47d9f2de85ca6`)
completed branch CI run `47195181592`. Receipt-bound status
(`vcs-read/4b6949c3f59b47b2a23691fba0dc6a76`) records success for Design
contracts, Flutter format/analysis/tests, the Linux portal runtime probe,
Windows debug, iOS language-field XCUI runtime, both macOS text-export
permission checks, the unsigned-evidence plan and the unsigned Windows artifact.
Android debug, iOS debug/simulator tests and the macOS debug/VoiceOver-gated
native-export check failed. Release-tag validation was skipped; it is a
version-tag-push check, not a result for this branch run. None of these results
establishes platform support or product acceptance.

The Android stage summary (`vcs-read/9cba2389783e48e4b1090c737b64c503`)
records build failure before emulator boot or protected-key instrumentation.
Its bounded diagnostic (`vcs-read/02c0a4fd2c3941058650d106982abd61`) reports
`failure_class=unknown`, `classification_basis=task_summary_malformed`, a 4 MiB
input bound and `retryable_http_429=false`. This establishes neither a build
cause nor Keystore behavior.

The iOS stage summary (`vcs-read/f320c4b1f6e847fd8347c497f5df9d98`) records a
successful debug build followed by native-test failure. Its schema-v4 XCTest
summary (`vcs-read/332548c89341447d8423db2ee7e9d212`) records a failed Keychain
create-only round-trip, eight `unknown` operation outcomes and
`marker_canary=unobserved`. The separate iOS language-field XCUI stage summary
(`vcs-read/12a822b30d1a40d3bdbab4c9c5e87a24`) records success. The Keychain
summary does not identify the failing operation or cause.

The macOS stage summary (`vcs-read/0af50dadea264e18a43f3ecd82a2e32a`) records
successful native-export compilation and VoiceOver probe, a skipped native
export UI test and a failed native Keychain test. Its schema-v4 Keychain summary
(`vcs-read/19aa5e1b5a7e4d24948e570765c49c9e`) records a failed create-only
round-trip, eight `unknown` operation outcomes and an unobserved canary; it does
not identify an operation or cause. The text-export permission stage summaries
(`vcs-read/dbd70a3ce1934e50b78005838c8e3e25` and
`vcs-read/312ecbd8381744cc828dc61773f15df0`) record success on arm64 and
x86_64. These bounded summaries do not establish hosted parser behavior beyond
the explicit canary result.

The Windows stage summary (`vcs-read/066dfdc74f8d4de88cdc54dd09471edb`)
records successful build and import-capture stages. Its fixed PE import summary
(`vcs-read/dca77449ac954ade871ac93dbb1c16e8`) identifies x64 `kotoha.exe`,
SHA-256 `ffb144f04d1f6716e2d205f717254567cab1b25c315da3c7908ae8c170bf5f13`,
size 90,624 bytes and no delay imports. This bounded import report does not
establish complete runtime closure, dynamic loading, platform support or
redistributability.

The complete exact-SHA artifact inventory (`vcs-read/133c054cc0504afe8368c532f34d97db`)
lists one Windows unsigned CI-evidence ZIP and no Android, iOS or macOS package
artifact. No raw CI log, `.xcresult`, ZIP or runtime-provider file was opened.

## Latest Windows CI-evidence artifact

The unsigned Windows artifact manifest
(`vcs-read/060954924761468488c51ad0dcd5dae5`) identifies a 12,257,450-byte
x86_64 ZIP with SHA-256
`61511eaae8478aa10203f564fa6e14e4919c5158b93eb057dbead50313f731e1`, source
revision `368b21ac8718044a92116f6e969cfe31dbf80df6`, run `47195181592`, attempt
1 and 90-day retention. It labels the file `unsigned_ci_evidence_only`, records
signing identity `none`, `installability_status=not_verified`,
`platform_support_status=not_established` and
`product_acceptance_status=not_established`. The `SHA256SUMS` sidecar
(`vcs-read/d5aa27e7d7864453b1bf534ddf5ba659`) repeats the digest; the disclosure
(`vcs-read/8a9f600a174546dcae9908a5271e61a2`) repeats the source and hash and
states that installation and execution outside CI are unverified. The ZIP was
not opened or independently hashed. This CI artifact is not a consumer release
and does not clear source, runtime, notices or acceptance gates.

## Unresolved packaging and product gates

The macOS packaging blocker from run `46819107878` remains unresolved: strict
nested-signature validation refused the stock `FlutterMacOS.framework`
signature because it was not explicitly ad hoc and retained team/authority
metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`). The available summary
does not establish exact signer provenance or a compliant alternative
packaging path. No signature was stripped, and the alternative unsigned-engine
route remains unverified.

The current user-facing workspace is a manual text-editing flow, not automatic
translation; no model/engine is adopted, and the development README is not a
release manual. Candidate-source, dependency, licence/notice and model
capability/consent audits remain open. No retained artifact has an acceptance
record tying actual capabilities, model/engine identity and platform outcomes
together. Persistence is disabled: v2 export/restore is an in-memory workspace
path, not encrypted saved storage, and save/reopen, backup/restore, format
migration and update recovery remain unverified. Diagnostics and operating
instructions still need artifact-specific validation.

Distribution, legal-clearance, signing, installability, persistence, consumer
acceptance and platform-support claims remain fail-closed. The unsigned Windows
artifact is one bounded branch CI artifact only; it does not establish runtime
closure, notices, release or support readiness.
