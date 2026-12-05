# Distribution evidence gates (F38)

This note states the current evidence boundary for design §22's quality and
distribution stage. It is not a release announcement, signing manifest, bill of
materials or product-acceptance result.

## Evidence required for distribution

A consumer-distribution claim requires evidence bound to the same exact
artifact: its hash and source revision; applicable signature and notarisation
state; complete selected dependency, source, licence and notice evidence; an
acceptance record matching actual capabilities and selected model/engine
identities; save-format conversion and update/restore evidence; and
user-facing instructions matching that artifact. CI success, debug builds,
probes and manifest fields alone do not establish installability, platform
support, runtime closure, acceptance or release readiness.

No developer signing or notarisation identity/credentials exist for any target
platform, and no release tag is authorized. Branch artifacts are unsigned CI
evidence only. Android release APKs require user-supplied signing before
installation; ad-hoc signatures are not a developer identity. Signature and
archive validation remains strict and fail-closed.

## Latest exact-head CI evidence

Publication `57f1169dd71605feed0a69c74f77c94fac66b4d811126d0e2befa52553993453`
(published SHA `a0d89138c8d99300f6d15bbb15851fb7517cca64`, source commit
`f9964beeb7292e9a0b9ccf526d96acf0fccce54c`, code digest
`8e16f1ac3ad39ba03935c23a66ff54e783120fe782a9eb7fd429816ca9f67a67`) ran CI
`47473183617`; exact receipt-bound status is `vcs-read/fd85aee2d431450b907986942cbe7c7f`.
Design contracts, Flutter format/analysis/tests, Linux portal probe, Windows
debug build, iOS debug/native tests and language-field XCUI, macOS debug/native
compile, both macOS text-export permission checks, and unsigned-evidence
planning passed. The VoiceOver-gated macOS export UI test and release-tag check
were skipped. Android debug failed; the unsigned macOS artifact check failed;
unsigned iOS and Windows artifacts were produced. No result establishes
consumer acceptance, platform support or release readiness.

The Android fixed failure record (`vcs-read/0fc1ad35b63f408caf4d96c1aad27c5c`)
reports `failure_class=unknown`, `classification_basis=no_failed_task_marker`,
and `reason=unclassified_failure`. Its stage summary
(`vcs-read/30fe816f5a4442d1b9ef57da093f13b5`) records build failure after
successful checkout, setup and dependency restore; emulator boot and both
instrumentation routes were skipped. No failure cause or Android storage,
provider or runtime behavior is established.

The Windows fixed stage summary (`vcs-read/0c23dcf95e6c46f0988ae667e786735c`)
records the listed debug/release build, draft-file, DPAPI, AEAD, export/import
and runtime-provider-capture stages as successful. This is bounded CI evidence;
it is not complete runtime closure or outside-CI support evidence, and raw
provider data was not inspected.

The iOS stage summary (`vcs-read/1e1557ba51f64085bd88be0a40ff708a`) and
schema-v5 XCTest summary (`vcs-read/ae91970f59634bf085ecdf07e73b83a6`) report
all 17 native cases passed, including Keychain create/read/duplicate/delete
and invalid-configuration behavior. This is simulator test evidence, not
physical-device or production-persistence evidence. The macOS stage summary
(`vcs-read/44c51f0068c34e84bcc977abb59b4b2d`) records successful native
Keychain test execution, but its schema-v6 Keychain summary
(`vcs-read/db0b595bd3534f9d83196ab70c5c1275`) reports exact
`missing_entitlement`: success-dependent create/read/duplicate/delete cases
were skipped; initial absence, invalid-configuration and error-reporting cases
passed. Successful macOS Keychain operations remain unverified. Both macOS
text-export permission checks passed independently.

## Unsigned artifacts and packaging limits

The exact artifact inventory (`vcs-read/8fda38e76f80431ca14561e3bb609a72`)
contains unsigned iOS and Windows CI-evidence bundles and fixed control files,
but no macOS app bundle. The iOS manifest (`vcs-read/5f051ae1ef1e4594a5a40a734c2467f4`)
identifies an arm64 unsigned bundle, SHA-256
`6057d8e502499d74b17285941b0390c526001fa8004668779b5515781272a897`, size
7,331,735 bytes, with no signing identity or provisioning profile. Its checksum
sidecar agrees (`vcs-read/5ce7f1140690409aa31da72159d97d66`) and its disclosure
states device installation/distribution are unverified
(`vcs-read/7591f30978c34557bf0008acff3368a0`).

The Windows manifest (`vcs-read/cdd933619a4449c383f6a773133b43a0`) identifies
an x86_64 unsigned bundle, SHA-256
`f18375e25fd1255cb32c3dfa21cce043b214fa71a898b61c07ec65ebe46ca0bd`, size
12,488,619 bytes. Its checksum sidecar agrees
(`vcs-read/fe2824c7550845fcb6eca24e21a4f985`); the disclosure says installation
and execution outside CI are unverified (`vcs-read/7bc4c61beea24ecebf37fbd7fd9c5651`).
Neither bundle was opened. Both manifests label their files
`unsigned_ci_evidence_only`, mark installability as `not_verified`, platform
support as `not_established`, and product acceptance as `not_established`.

The macOS unsigned-artifact job failed closed with category
`not_explicitly_adhoc`. Its redacted cleanup diagnostic
(`vcs-read/918da4ac512f409e9024a4312759487e`) reports
`authority_metadata=present`, `team_identity=present`,
`signature_field=unreported`, and `signature_size=reported`; it does not
identify a component role or establish signer provenance or a compliant
packaging alternative. No signature
was stripped or relabelled, and no macOS app artifact was produced.

Source commit `f9964be` in `.github/workflows/ci.yml` configures the macOS
Flutter/Xcode build with code signing disabled, then invokes fail-closed cleanup
before unsigned-bundle verification. The `not_explicitly_adhoc` report therefore
locates the rejection in post-build cleanup, but does not identify which code
component or input carried the metadata. The current workspace cleanup/verifier
adds a fixed `component_role` field on code-object signature failures
(`app_bundle`, `app_extension`, `plugin_bundle`, `dynamic_library`, `framework`,
`xpc_service`, `executable`, or `other_code`) and suppresses dynamic paths and
signature identities from failure text. It preserves the existing ad-hoc-only
removal rule and has focused local coverage
(`commands/c03024f3fc37490c956563019d84cdfc`,
`commands/ee8d9630817c4f6da29bf5f6e7146d55`); this change is not yet in a hosted
macOS run. A component role narrows the type of rejected object but cannot
prove its origin; exact build provenance and a later redacted report are still
required.

## Current product and unresolved gates

The current user-facing workspace is a manual text-editing flow, not automatic
translation. No model or engine is adopted; model assets remain separately
user-managed. The v2 export/restore path is in-memory, not encrypted saved
storage; save/reopen, backup/restore, migration and update recovery are not
verified. The development README is not a release manual, and no retained
artifact has an acceptance record tying actual capabilities, model/engine
identity and platform outcomes together.

Candidate source/runtime closure, applicable licences and notices, Unicode
provenance, Windows redistribution, model/capability/consent management and
quality evidence remain separate open gates; see
[`translation_route_audit.md`](translation_route_audit.md). Persistence,
consumer distribution, installability, platform support and release claims
remain disabled until their exact evidence requirements are met.
