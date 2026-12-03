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

## Latest exact-head CI status

Publication `cb44ae5d13fca3fff5d805903fbe510c127abce9baa15354daeb9cd5deb64721`
(published SHA `8796dec7857a261ec37de03029d7bdb037cbd7e6`, source commit
`1e9220c3063d9522f5ec8665bfb4ace3b59aee9e`, code digest
`31123c5a82ef1f67c7c2cccc08419bae51423d9d9ea27f8202b3f39dfc6448cc`)
completed CI run `47180421729`. Receipt-bound status
(`vcs-read/8f4d4139071441739bbe0e70dfbea088.json`) records success for Design
contracts, the Linux portal runtime probe, Flutter format/analysis/tests, both
macOS export-permissions checks, the iOS language-field XCUI runtime and the
unsigned-CI evidence plan. Android debug, iOS debug/simulator, macOS native
export/Keychain and Windows debug checks failed. Release-tag validation and
the unsigned platform-artifact job were skipped. The complete artifact
inventory (`vcs-read/94e3ce842d1d4618b8e0410fd8f62751.json`) contains summaries
and log records but no package artifact; no raw log was opened.

The iOS stage summary (`vcs-read/2ef6bedd82f4443688c0f4be0cc5421c.json`)
records successful dependencies and debug build followed by native-test
failure. Its schema-v4 XCTest summary
(`vcs-read/f29c09c1ea054046add546fe4a7f8818.json`) records passing import,
privacy-cover and memory-profile cases, a failed Keychain create-only
round-trip, eight `unknown` Keychain operation outcomes, and a canary
`expected_failure` with `marker_canary=unobserved`. The current source includes
the parser corrections `7b9bdad` and `9d0a0f5`; this hosted output still does
not demonstrate the parser's observed-marker branch or identify a failing
operation/cause.

The macOS stage summary (`vcs-read/8a602dd2fe4843599a9960be55b40474.json`)
records failed native Keychain tests, skipped native export UI, and successful
native export compilation and VoiceOver probe. The schema-v4 Keychain summary
(`vcs-read/c37cb1e10b5b42e78c07ad6c46f9b22d.json`) likewise records a failed
create-only round-trip, eight `unknown` operation outcomes and
`marker_canary=unobserved`. Neither Apple summary establishes a cause. The
Android stage summary (`vcs-read/57d2540017e743f18904bafd99f53cde.json`) records
build failure with emulator and both instrumentation steps skipped; its
bounded diagnostic (`vcs-read/fd34845121674d53bfec01821f763215.json`) reports
`failure_class=unknown`, `classification_basis=task_summary_malformed`, a 4 MiB
input bound and `retryable_http_429=false`. This does not establish a build
cause or Keystore behavior. Windows debug failed; no cause is inferred.

## Latest retained package artifact

The newest run that produced a package remains run `47172759856` from
publication `71344ae3033a2018fcc4ab2ed3a758bdb83e38f7862d8eb07f1211e5a6a8555c`
(published SHA `61c46f4c689da5cbc8421df9f301dc44e7f1a956`, source commit
`fabf2b4d50a68d659624e83a5174af540015d471`). Its artifact inventory
(`vcs-read/aac8fbf8f13a468ba989fc033ae1da3c.json`) lists one unsigned Windows
CI-evidence ZIP and no Android, iOS or macOS packages. The Windows manifest
(`vcs-read/1165b5ee1a0840be9c8b1160c094bc8a.json`) records an x86_64 package
built on AMD64 with ZIP SHA-256
`1767c7bf2ed982809b0c4c6bc2e96bfe329621309ab324f58c5b237f9eb65294`, size
12,257,450 bytes and 90-day retention. It is classified
`unsigned_ci_evidence_only` with signing identity `none`; the ZIP was not
opened or independently hashed. The Windows stage and import summaries
(`vcs-read/9e34977818bb40af9415378760e6a7ac.json`,
`vcs-read/ccbe03c3f92e40f6804e43c0bb5e5f9c.json`) describe a bounded release
build/runtime-provider capture and a 90,624-byte x64 `kotoha.exe`; they do not
establish installability or runtime closure.

## Unresolved packaging and product gates

The macOS packaging blocker from run `46819107878` remains unresolved: strict
nested-signature validation failed because stock `FlutterMacOS.framework`
retained team/authority metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`).
No signature was stripped, and the alternative unsigned-engine route remains
unverified.

The current user-facing workspace is a manual text-editing flow, not automatic
translation; no model/engine is adopted, and the development README is not a
release manual. Candidate-source, dependency, license/notice and model
capability/consent audits remain open. No retained artifact has an acceptance
record tying actual capabilities, model/engine identity and platform outcomes
together. Persistence is disabled: v2 export/restore is an in-memory workspace
path, not encrypted saved storage, and save/reopen, backup/restore, format
migration and update recovery remain unverified. Diagnostics and operating
instructions still need artifact-specific validation.

Distribution, legal-clearance, signing, installability, persistence, consumer
acceptance and platform-support claims remain fail-closed. The unsigned Windows
artifact is one bounded branch build only; it does not clear runtime closure,
notices, release or support gates.
