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

Publication `4953494c88addfdf463bf22bff7e05728f36c2ad79b7e6ab8fe2168a68f30c71`
(published SHA `6cc3364a836b34c5892243d5f1326dee0151ff30`, source commit
`19483124694ebaeefbc504faf81d8516bed6ed59`, code digest
`c1e0bfd98b6c9a2b3dc5b15e697c5ceffa625fa5106647f40a3ebed53235d813`) ran
branch CI run `47458114229`. Receipt-bound status
(`vcs-read/9fa58db3d01f4f579e2f6ec789934cc6`) records success for Design,
Flutter, Linux portal, Windows debug, iOS debug/native tests, iOS language-field
XCUI, macOS debug/native-export job, both macOS text-export permission checks,
the unsigned-evidence plan, and unsigned Windows/iOS artifacts. Android debug
failed. Release-tag validation was skipped because it is a version-tag-push
check. The unsigned macOS artifact check failed; its fixed cleanup diagnostic
(`vcs-read/9d4da57538444f36beed7f1381ce42b7`) classifies the failure as
`not_explicitly_adhoc`. This category does not identify a compliant packaging
alternative or establish signer provenance. These checks do not establish
product acceptance or platform support.

Android's fixed stage summary (`vcs-read/9347c315a5e946b88945b017e0bc692e`)
records checkout, Flutter/Java setup, dependencies and cache restore success,
build failure, and skipped emulator plus both instrumentation routes. The
bounded diagnostic (`vcs-read/44df317636664dfebf9e77f2460a855b`) reports
`failure_class=unknown`, `classification_basis=no_failed_task_marker`, and
`reason=unclassified_failure`; neither the cause nor Android runtime behavior
is established.

The iOS stage summary (`vcs-read/aa127308b5c24a688f2915418e9e270a`) records
successful debug build and native tests. Its fixed schema-v5 XCTest summary
(`vcs-read/29836d44cb5a4f6d9d4d6a77e57702ff`) reports all listed cases passed,
including the isolated native Keychain create/read/duplicate/delete and
invalid-configuration cases. This is simulator XCTest evidence, not proof of
production persistence or physical-device behavior. The iOS language-field
XCUI check is separate UI evidence.

The macOS stage summary (`vcs-read/9e1e9cc348704df1bdee749f779815cf`) records
native Keychain test-step success and successful native-export compilation and
VoiceOver probe, but the native export UI test was skipped. The fixed schema-v6
Keychain summary (`vcs-read/d65d6f341fda44e583da7e6d8684bcaf`) reports the exact
`missing_entitlement` category: success-dependent create/read/duplicate/delete
cases were skipped, while absence, invalid-configuration and error-reporting
cases passed. This validates the unsigned macOS skip policy only; successful
macOS Keychain operations remain unverified. No production Keychain semantics
were changed.

The Windows stage summary (`vcs-read/2aedb0d040a04b01b0ed08f56b6d0b4e`)
records successful debug/release builds and bounded DPAPI, encrypted-file,
key-initializer, import and runtime-provider capture steps. The complete exact-SHA
artifact inventory (`vcs-read/f177723f0d734c1894b5562169197ea0`) lists Windows
and iOS unsigned CI-evidence ZIPs plus the fixed macOS signature-cleanup
summary; no macOS package or Android package is present. Fixed summaries and
control manifests were read; no raw log, `.xcresult`, ZIP or runtime-provider
file was opened. The artifacts are not consumer releases and do not establish
runtime closure, redistributability, installation, execution or support.

## Latest Windows CI-evidence artifact

The unsigned Windows artifact manifest
(`vcs-read/d62acb9fae114249a8b43faeb0be0352`) identifies a 12,488,619-byte
x86_64 ZIP with SHA-256
`2971e2370eabccda821de232ffbf2dc01f1108302dc45292c05e69c54e3293b8`, source
revision `6cc3364a836b34c5892243d5f1326dee0151ff30`, run `47458114229`, attempt
1 and 90-day retention. It labels the file `unsigned_ci_evidence_only`, records
signing identity `none`, `installability_status=not_verified`,
`platform_support_status=not_established` and
`product_acceptance_status=not_established`. The `SHA256SUMS` sidecar
(`vcs-read/3a2bf5169a9b4e5ab5aabdb0a31334a6`) repeats the digest; the disclosure
(`vcs-read/8085a036c24748869f18af2123d08184`) repeats the source and hash and
states that installation and execution outside CI are unverified. These fixed
control files were read; the ZIP was not opened or independently hashed. This
CI artifact is not a consumer release and does not clear source, runtime,
notices or acceptance gates.

## Unresolved packaging and product gates

The macOS packaging blocker remains unresolved. On exact run `47458114229` /
SHA `6cc3364a836b34c5892243d5f1326dee0151ff30`, unsigned artifact CI failed;
the fixed cleanup diagnostic (`vcs-read/9d4da57538444f36beed7f1381ce42b7`)
reports `category=not_explicitly_adhoc`. Prior bounded evidence from run
`46819107878` records strict nested-signature validation refusing the stock
`FlutterMacOS.framework` signature because it was not explicitly ad hoc and
retained team/authority metadata (`vcs-read/2f3aaf441b464a0dbc029f53fd6302c3`).
These summaries do not establish exact signer provenance or a compliant
packaging alternative. No signature was stripped; the alternative
unsigned-engine route remains unverified.

The current user-facing workspace is a manual text-editing flow, not automatic
translation; no model/engine is adopted, and the development README is not a
release manual. Candidate-source, dependency, licence/notice and model
capability/consent audits remain open. No retained artifact has an acceptance
record tying actual capabilities, model/engine identity and platform outcomes
together. Persistence is disabled: v2 export/restore is an in-memory workspace
path, not encrypted saved storage, and save/reopen, backup/restore, format
migration and update recovery remain unverified. Diagnostics and operating
instructions still need artifact-specific validation.

The pinned llama.cpp Windows CPU candidate
(`31424b7cf14604ca65a9195123da1413f31c4472`) remains unadopted. Its generated
`src/unicode-data.cpp` (SHA-256
`5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`, receipt
`193c5c46ac34555ff1e0eac5f6b751ea6a690255bd79e5c04dffffe3cc68619a`) is
produced by `scripts/gen-unicode-data.py` (SHA-256
`a3ac72675619833115058e33a03d0102205fb3b7c8e8e6d79e18ff2ec86dba55`, receipt
`ca8304da1b2c656f52e06a0645d5315636a49246d29e977c89053f44ba5ebd2d`; the
pinned script body is also retained as `mizu_fetch/b71fdf67cd649a901d818a0c860c48f8e4dbeb46cc5fb54427bde6ba5150f791`,
SHA-256 `a3ac72675619833115058e33a03d0102205fb3b7c8e8e6d79e18ff2ec86dba55`).
The generator reads `UnicodeData.txt` from the moving `/Public/UCD/latest/ucd/`
URL without recording an input digest; that file supplies category flags and
lowercase/uppercase mappings. It also emits a hard-coded White_Space scalar set
whose source comment points to moving `PropList.txt`, without fetching or hashing
that input. Separately, Python `unicodedata` supplies NFD mappings and the
canonical combining-class, decomposition and composition tables. The pinned
generated file identifies the latter tables as Unicode 16.0.0 at line 7035;
this versions the Python contribution, not the UCD-derived categories/case
mappings or exact White_Space provenance (`experiments/bc72b99345324dc89bf52766a5af7b21`).
A bounded scan of the complete generated file found no `copyright` or `license`
text (`experiments/5c8a0f57a8a541cc93332ef19edac75b`); that does not establish
whether or how Unicode terms apply. No historical UCD input bytes, digest or
generation environment is retained, so the exact UCD version and notice
applicability remain unresolved.

GitHub file history records both generator and generated file last changed in
upstream commit `10da8c463f735c7eaff904c6474e6cf38dccbe83` on 2026-10-14
(receipts `cb8b9f28203f3d49ab24127a986ab27e61e3098800b7beafbfe10c4c0f6006ec`
and `bd6ef93834d27f44f271a3827318d4c5971f52da0b168458dfbc975f00f9a545`), but
no exact downloaded input or generation manifest is retained. The current
official `UCD/latest/ReadMe.txt` identifies UCD 18.0.0 (receipt
`1c7aeb56f4ee191c5d014cc0a157eb78a6838a4d37498a70beedf9fc2cb861fc`); this
does not prove the historical generator input.

Unicode's licensing policy says data files are generally under Unicode License
v3 and distinguishes its coverage of data files from MIT (receipt
`bf9ef875987f076aa0f2e25f429f613c21c11e74454d730d58fa86eefe966d4c`), while the
pinned repository root `LICENSE` is MIT (receipt
`9f22a2461fd8cbd6ff4451073c8a1aba653fff6f77da8b1902818f4e1d06667f`). Exact UCD
provenance, applicable terms/copyright notice and delivery plan therefore
remain unresolved; the separately bundled Unicode 17 `DerivedBidiClass.txt`
notice in `design/unicode_bidi_audit.md` is not evidence for this generated
table. Do not infer data clearance from the root MIT license or enable engine
use until the exact input, notice obligations and selected runtime closure are
established.

Distribution, legal-clearance, signing, installability, persistence, consumer
acceptance and platform-support claims remain fail-closed. The unsigned Windows
artifact is one bounded branch CI artifact only; it does not establish runtime
closure, notices, release or support readiness.
