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

## Revision-bound CI checkpoint

The following checks are pinned to the stated publication, SHA, and run; they
are not a claim about the current branch head.

Publication `d9dc35bbc8cdf956b8ae901b4bd86f4820adc4fef7a899de91fdc6e60ca13f6b`
(published SHA `7ef3211c814ac6c409109ebee6f6def9fbb78d5e`, source commit
`3089c40a7e6a02e3cc95044a79ae17e9d02478da`, code digest
`d1461e79500bb9781255a558ec2c92f2ff05435b7fee95a2127298f8de1be09c`) ran CI
`47488686290`; exact status is `vcs-read/d7ec77924ddc4eefba6b846d19cc7b84`.
Design contracts, Flutter format/analysis/tests, Linux portal probe, Windows
debug, iOS Simulator and language-field XCUI, macOS debug and both macOS
text-export permission checks passed. The Unicode normalization replay also
passed (`vcs-read/072ed4a2ec4141da91b56f476ade209e`), but checks pinned hashes and
normalization-suffix equality only; it does not establish historical UCD input
provenance. Release-tag validation was skipped; no release tag is authorized.

The fixed iOS native summary lists all 17 cases passed
(`vcs-read/94434ac0553342a3979e5336533fc7a8`); this is Simulator evidence, not
physical-device or production-persistence evidence. The fixed Windows stage
summary reports debug/release builds, draft-file, AEAD, DPAPI, import and
text-export stages passed (`vcs-read/118b0dc22fe84ad8aa0ef618a1874772`). This
later pass does not explain the earlier `draft_file_backend_test` failure in
run `47463191411`; its cause remains unknown. The macOS stage summary records a
successful Keychain test command but skips the native export UI test
(`vcs-read/7f650b98e5a84bed9dafb3ce503012e9`). The fixed Keychain summary
reports `missing_entitlement`: six success-dependent cases were skipped and
four absence/configuration/error cases passed
(`vcs-read/23d03d9c32f94157a167dd6f9a400cb2`). A successful test command does
not establish successful macOS Keychain operations.

Android debug failed with `failure_class=unknown`,
`classification_basis=no_failed_task_marker`, and
`reason=unclassified_failure` (`vcs-read/2159e0920acb4ac3b82b1a5c68d40496`).
Its fixed stage summary records build failure after checkout, setup and
dependency restore; emulator boot and instrumentation were skipped
(`vcs-read/5fcd5b2213dc4dbca08c2e2a1a8cf848`). No failure cause or Android
storage, provider or runtime behavior is established. These bounded outcomes
do not establish consumer acceptance, platform support or release readiness.

## Unsigned artifacts and packaging limits

The exact artifact inventory (`vcs-read/e4e01d55f48f498191f94c1de908bbac`)
contains unsigned iOS and Windows CI-evidence bundles and fixed control files,
but no macOS app bundle. Only manifests, disclosures, checksums and fixed
summaries were inspected; neither archive was opened.

The iOS manifest (`vcs-read/c2aa8255724e4029bf5929d31c48b423`) identifies an
arm64 unsigned CI-evidence bundle, SHA-256
`43701bcccff77451a4367ea3aad9e06583c70b1a08962d632804334cc43262ff`, size
7,331,734 bytes. Its `SHA256SUMS` file agrees
(`vcs-read/492b740c90174fb7b94070ce35b02aec`). The manifest has no signing
identity and marks installability `not_verified`, platform support
`not_established`, and product acceptance `not_established`; its disclosure
states there is no provisioning profile and device installation/distribution
are not verified (`vcs-read/616417f5ef8f4eca96ff4aa62d44669b`). This is not a
consumer release.

The Windows manifest (`vcs-read/f1066a3155994c028142177ccb55182b`) identifies
an x86_64 unsigned CI-evidence bundle, SHA-256
`c7710ebc9c151ccccaf746b9dfe8241e1578d95bf80e8efc21d5efbb2b694fbd`, size
12,488,620 bytes. Its `SHA256SUMS` file agrees
(`vcs-read/2fdb61efc95a44c5ae4e6a19e37b0612`). It has no signing identity and
marks installability `not_verified`, platform support `not_established`, and
product acceptance `not_established`; the disclosure says installation and
execution outside CI are unverified (`vcs-read/bfbfd1c57130454da9199a4ff103ee33`).
This is not a consumer release.

The macOS unsigned-artifact job failed closed with category
`not_explicitly_adhoc`. Its fixed cleanup diagnostic
(`vcs-read/0005bf22ed4149168622dcc1c1ed9a6d`) reports
`component_role=framework`, `authority_metadata=present`,
`team_identity=present`, `signature_field=unreported`, and
`signature_size=reported`; it does not establish signer provenance or a safe
cleanup route. The inventory contains no macOS app. The failure diagnostic omits the
success-only removal count, so it establishes only that the rejected framework was
not removed and no package was produced; whether earlier eligible signatures were
removed before rejection is unknown.
The workflow at source commit
`f9964be` disables code signing for the macOS Flutter/Xcode build before
fail-closed cleanup; a component role alone cannot establish the object's
origin or a compliant packaging alternative. Exact build provenance and a safe
packaging path remain unresolved.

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
