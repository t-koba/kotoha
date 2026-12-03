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

Publication `f616013ba0136cbc0e1e9963cfde4f09df1a87d4934453f6e65e0b666846ea81`
(published SHA `2dead5782e6cde5c875147b0b24ec34a3231ab5e`, source commit
`b661235c2fcb910b0a6ff816d95ecdde68fb5821`, code digest
`27c23d752263e7b7aef09d3687738891f82af2c9ff45929313e60534df8b4927`)
completed CI run `47186481463`. Receipt-bound status
(`vcs-read/7787ab5b38154e6b84b7dd382d8f56ea`) records success for Design
contracts, Flutter format/analysis/tests, the Linux portal runtime probe, both
macOS text-export permission checks, iOS language-field XCUI runtime, Windows
debug, the unsigned-CI-evidence plan and the unsigned Windows CI artifact.
Android debug, iOS debug/simulator tests and macOS debug/native Keychain tests
failed; release-tag validation was skipped. These checks do not establish
platform support or product acceptance.

The iOS stage summary (`vcs-read/688acfd3180642f0942b6c802c9d8dcf`) records a
successful debug build followed by native-test failure. Its schema-v4 XCTest
summary (`vcs-read/1716b59bd0284625b7d7c7b3ec66006c`) records passing terms-import,
privacy-cover and memory-profile cases, but a failed Keychain
create-only round-trip, eight `unknown` operation outcomes and
`marker_canary=unobserved`. The macOS stage summary
(`vcs-read/911cdaedcbdf4240985bf75919fd8cc9`) records failed native Keychain
tests, skipped native export UI, and successful native export compilation and
VoiceOver probe. Its schema-v4 Keychain summary
(`vcs-read/54e4b6c71faa4cbfb1e3725ff3ffbfdb`) likewise records a failed
create-only round-trip, eight `unknown` operation outcomes and an unobserved
canary. Neither Apple result identifies the failing operation or cause; the
canary visibility does not establish hosted parser behavior beyond its
explicit `unobserved` result.

The Android stage summary (`vcs-read/1064bedb36b74aa5a5bf21cac4597fd0`)
records APK build failure before emulator or protected-key instrumentation.
Its bounded diagnostic (`vcs-read/76bf87dbe70147ad920ee3cf267709cd`) reports
`failure_class=unknown`, `classification_basis=task_summary_malformed`, a 4 MiB
input bound and `retryable_http_429=false`. This establishes neither a build
cause nor Keystore behavior.

The complete exact-SHA artifact inventory (`vcs-read/204f0514de3740a7a570c7c11ecc2982`)
lists one Windows unsigned CI-evidence ZIP and no Android, iOS or macOS package
artifact. No raw CI log, `.xcresult`, ZIP or runtime-provider file was opened.

## Latest Windows CI-evidence artifact

The unsigned Windows artifact manifest
(`vcs-read/d76c84921eda4b0bae12a62182932aeb`) identifies a 12,257,450-byte
x86_64 ZIP with SHA-256
`43c4c0ff8e1c4487231a526d5244986b9579c6b652af9909c1fba4ef2f637691` and
labels it `unsigned_ci_evidence_only`. It records signing identity `none`,
`installability_status=not_verified`, `platform_support_status=not_established`
and `product_acceptance_status=not_established`. The `SHA256SUMS` sidecar
(`vcs-read/5f042df1cb3d4a728784317f744dc377`) repeats the manifest hash; the
ZIP was not opened or independently hashed. This CI artifact is not a consumer
release and does not clear source, runtime, notices or acceptance gates.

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
