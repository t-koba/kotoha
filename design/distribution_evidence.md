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
`47473183617`; exact receipt-bound status is `vcs-read/820384227c7442b8be4b50ac318c52f8`.
Design contracts, Flutter format/analysis/tests, Linux portal probe, Windows
debug build, iOS debug/native tests and language-field XCUI, macOS debug/native
compile, both macOS text-export permission checks, and unsigned-evidence
planning passed. The VoiceOver-gated macOS export UI test and release-tag check
were skipped. Android debug failed; the unsigned macOS artifact check failed;
unsigned iOS and Windows artifacts were produced. No result establishes
consumer acceptance, platform support or release readiness.

The Android fixed failure record (`vcs-read/c1cc8c62a8b54b00ad27e0e986220312`)
reports `failure_class=unknown`, `classification_basis=no_failed_task_marker`,
and `reason=unclassified_failure`. Its stage summary
(`vcs-read/711468eb0481441087993937388169b7`) records build failure after
successful checkout, setup and dependency restore; emulator boot and both
instrumentation routes were skipped. No failure cause or Android storage,
provider or runtime behavior is established.

The Windows fixed stage summary (`vcs-read/8ac049ac24144f7996cc851fd4e6cc5f`)
records the listed debug/release build, draft-file, DPAPI, AEAD, export/import
and runtime-provider-capture stages as successful. This is bounded CI evidence;
it is not complete runtime closure or outside-CI support evidence, and raw
provider data was not inspected.

The iOS stage summary (`vcs-read/b2be59c187374fa9841b75ea06e7bfc9`) and
schema-v5 XCTest summary (`vcs-read/d3a0bfd6b2fd4bdfaecaa4360982814b`) report
all 17 native cases passed, including Keychain create/read/duplicate/delete
and invalid-configuration behavior. This is simulator test evidence, not
physical-device or production-persistence evidence. The macOS stage summary
(`vcs-read/199fec86da1d4c0dba061f396922f650`) records successful native
Keychain test execution, but its schema-v6 Keychain summary
(`vcs-read/48bafb8b49ed4def9557c196b9c92c9d`) reports exact
`missing_entitlement`: success-dependent create/read/duplicate/delete cases
were skipped; initial absence, invalid-configuration and error-reporting cases
passed. Successful macOS Keychain operations remain unverified. Both macOS
text-export permission checks passed independently.

## Unsigned artifacts and packaging limits

The exact artifact inventory (`vcs-read/4a56e127bde845cab418d7da375f0f9c`)
contains unsigned iOS and Windows CI-evidence bundles and fixed control files,
but no macOS app bundle. The iOS manifest (`vcs-read/8bc32f5e05b04e12b975aa7acfb1ba24`)
identifies an arm64 unsigned bundle, SHA-256
`6057d8e502499d74b17285941b0390c526001fa8004668779b5515781272a897`, size
7,331,735 bytes, with no signing identity or provisioning profile. Its checksum
sidecar agrees (`vcs-read/da302485f3b34fe6bb68f7e87a48d0da`) and its disclosure
states device installation/distribution are unverified
(`vcs-read/b8c70a2f374741f7a3cce20aa8de5d27`).

The Windows manifest (`vcs-read/d428d2fc6f954809b457170717f7b302`) identifies
an x86_64 unsigned bundle, SHA-256
`f18375e25fd1255cb32c3dfa21cce043b214fa71a898b61c07ec65ebe46ca0bd`, size
12,488,619 bytes. Its checksum sidecar agrees
(`vcs-read/499a7a1f3fdd40cf96691b57b4fe4893`); the disclosure says installation
and execution outside CI are unverified (`vcs-read/e7dcc0178899432eb15fb4fd99d3cd99`).
Neither bundle was opened. Both manifests label their files
`unsigned_ci_evidence_only`, mark installability as `not_verified`, platform
support as `not_established`, and product acceptance as `not_established`.

The macOS unsigned-artifact job failed closed with category
`not_explicitly_adhoc`. Its redacted cleanup diagnostic
(`vcs-read/cbf333b9c0444de3abcf26e181dbddb9`) reports
`authority_metadata=present`, `team_identity=present`,
`signature_field=unreported`, and `signature_size=reported`; it does not
establish signer provenance or a compliant packaging alternative. No signature
was stripped or relabelled, and no macOS app artifact was produced.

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
