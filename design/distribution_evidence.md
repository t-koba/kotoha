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

Publication `343c071f973cc8b48a08691367cc77523257b4472f61c21e91dde054148d760c`
(published SHA `af9fc33b8f67270a962fe6fe7f15bd65804bdc9b`, source commit
`0db4962026126435160fc1fc23bdb7df36266502`, code digest
`e8c05a5a90b5fde3752c725e1fe90df97f36090e5b00a10a65a5a1348178056f`) ran CI
`47483172433`; exact receipt-bound status is
`vcs-read/8e4bc509bce748ce8b7e28efe083ea50`. Design contracts, Flutter
format/analysis/tests, Linux portal probe, Windows debug, iOS Simulator and
language-field XCUI, macOS debug, and both macOS text-export permission checks
passed. The iOS native summary reports all 17 listed cases passed
(`vcs-read/20836864184447238cebf6437bbf8ba0`); this is Simulator evidence, not
physical-device or production-persistence evidence. The macOS stage summary
records `native_keychain_test=success` but `native_export_ui_test=skipped`
(`vcs-read/d6298998169d4299a5c70a700ca2c59f`). The fixed Keychain summary
reports `missing_entitlement`: six success-dependent cases were skipped and
four absence/configuration/error cases passed
(`vcs-read/efcbba42d31f4febbe6b21447649570b`). A successful test command does
not establish successful macOS Keychain operations. The release-tag check was
skipped; no release tag is authorized.

Android debug failed with `failure_class=unknown`,
`classification_basis=no_failed_task_marker`, and
`reason=unclassified_failure` (`vcs-read/007e268b0e4144848f3e77e698f9c28c`). Its
fixed stage summary records successful checkout, setup and dependency restore,
then build failure; emulator boot and instrumentation were skipped
(`vcs-read/0dceb519fe394aa1ae4dca53478e3053`). No failure cause or Android
storage, provider or runtime behavior is established. The Windows stage passed,
including its draft-file backend test in this run
(`vcs-read/9a252d3a343746c08192b025568bfdf1`); this later pass does not explain
the earlier failure. These bounded CI outcomes do not establish consumer
acceptance, platform support or release readiness.

## Unsigned artifacts and packaging limits

The exact artifact inventory (`vcs-read/b9c1dfb2c34144478a9fe06012caa586`)
contains unsigned iOS and Windows CI-evidence bundles and fixed control files,
but no macOS app bundle. The iOS manifest
(`vcs-read/c5d1c3871e154d5e985fb681185a61ab`) identifies an arm64 unsigned
bundle, SHA-256
`896fc2c66686e633686e059276ffa23ecabced79ddaf23aa8753b800d86ee937`, size
7,331,735 bytes, with no signing identity or provisioning profile. Its
user-facing disclosure says device installation and distribution are not
verified (`vcs-read/3378266021f24c3eb5d695007079fa5f`). The Windows manifest
(`vcs-read/8ea7b3070856468e86b7a90e5a065504`) identifies an x86_64 unsigned
bundle, SHA-256
`904fe8dc600a8e9a482ee5618a3f0c0b8740869b84334a7ff3d52e51e875c359`, size
12,488,618 bytes; its disclosure says installation and execution outside CI
are unverified (`vcs-read/279c8e9bfb524b57bca101fecadcc685`). Both manifests mark
installability `not_verified`, platform support `not_established`, and product
acceptance `not_established`. Neither bundle was opened.

The macOS unsigned-artifact job failed closed with category
`not_explicitly_adhoc`. Its redacted cleanup diagnostic
(`vcs-read/dfca3cbb593246258340d12e357a4b50`) reports
`component_role=framework`, `authority_metadata=present`,
`team_identity=present`, `signature_field=unreported`, and
`signature_size=reported`; it does not establish signer provenance or a
compliant packaging alternative. The artifact inventory contains no macOS app.
No signature was stripped or relabelled. The workflow at source commit
`f9964be` disables code signing for the macOS Flutter/Xcode build, then runs
fail-closed cleanup before unsigned-bundle verification. This hosted report
confirms the fixed component-role field is emitted, but a role narrows object
type only; it cannot establish the object's origin or a safe cleanup route.
Exact build provenance and a compliant packaging path remain unresolved.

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
