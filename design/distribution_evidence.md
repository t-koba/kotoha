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

For publication `230bc168052a609e215bd974ce4aa9cda6a956c101db8e74c042c68683fca3bf` (source
commit `d579431e2561dc2b6229a2fa2314a51c7376148b`, code digest
`0b8be63eb51d49359a7f6e69b89ad08dc7a04699d229ff98f182e7b3c732e84a`), the exact
`CI / Unsigned macos CI artifact` job (run `47512273340`, job `145655776725`) failed on SHA
`ba1bb23bd73d71e2ab29ce5816a28339cab15319` (`vcs-read/de616cde05794541996d05dcd2024757`,
publication record `vcs-read/e4ecda04d3064e2b8f11b80a65cc2a58`). Its complete artifact inventory
contains the fixed cleanup diagnostic but no `unsigned-signature-verification.json` or macOS
package (`vcs-read/7324f945ad5647cdacdf88e6b4189b7b`). The diagnostic
(`vcs-read/8d0100b8103e44bebb048e436bc93df8`) reports `outcome=failure`,
`category=not_explicitly_adhoc`, `component_role=framework`,
`authority_metadata=present`, `team_identity=present`, `signature_field=unreported`, and
`signature_size=reported`; it does not establish signer provenance.

At that exact source commit, the workflow requires one macOS Release `.app` and first passes that
built bundle to `strip_adhoc_apple_signatures` with the cleanup diagnostic path. Under
`set -euo pipefail`, `check_unsigned_apple_bundle`, architecture extraction, zip creation and
manifest generation follow. The failed job, retained cleanup report, and absent verifier report
and package locate the rejection in cleanup before verification or packaging. This is a bounded
correlation from the generated Release app input to the cleanup stage and fixed rejected role
`framework`; it does not identify the nested component's source or the stage where its signature
entered the build. The workflow configures Flutter/Xcode code signing as disabled for the build,
but that setting does not establish why the framework carries signature metadata. The successful
`macos-ci-stage-summary` is for a separate debug-build/UI-test job, not this failed packaging job
(`vcs-read/5103ca4ae58149068388c7e74a397415`).

The failure diagnostic omits the success-only removal count, so it establishes only that the
rejected framework was not removed and no package was produced; whether earlier eligible
signatures were removed before rejection remains unknown. Keep the packaging gate fail-closed;
component role and cleanup stage do not prove signer provenance or a compliant packaging
alternative.

## Current product and unresolved gates

The current user-facing workspace is a manual text-editing flow, not automatic
translation. No model or engine is adopted; model assets remain separately
user-managed. The v2 export/restore path is in-memory, not encrypted saved
storage; save/reopen, backup/restore, migration and update recovery are not
verified. The development README is not a release manual, and no retained
artifact has an acceptance record tying actual capabilities, model/engine
identity and platform outcomes together.

At pinned upstream llama.cpp revision
[`31424b7cf14604ca65a9195123da1413f31c4472`](https://github.com/ggml-org/llama.cpp/tree/31424b7cf14604ca65a9195123da1413f31c4472),
raw-file SHA-256 identities are:

| File | SHA-256 | Fetch receipt |
| --- | --- | --- |
| `LICENSE` | `94f29bbed6a22c35b992c5c6ebf0e7c92f13b836b90f36f461c9cf2f0f1d010d` | `39c7b4d6ed2a88a343f4b826156c840eb1daf3e01ceea514bd4f1fc633e0da9f` |
| `ggml/src/ggml-cpu/ops.cpp` | `071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73` | `ef609cbd113c91fec20acbdc96ff6b06d913460887389b0573908954764b2ede` |
| `ggml/src/ggml-cpu/vec.h` | `6afaaa70b626987e15dc37594e434a0cec28437b02391e8f72367239654ec768` | `c92ccbb07913e09f09f229fd532bfb85c703c4c2a0b65c29dab02207a00eab7d` |
| `src/llama-vocab.cpp` | `ac6fd43eca27c67a213a98e27b87e8ca1f26d8d82a63e79543a06ca64ef10a95` | `9a4b0958fd562a28eef36525d97b37364fabccd706baf90e2f362bb44e7afe7f` |
| `src/llama-sampler.cpp` | `6313214bf0a4146036f3d62846299cba4fa9804757c353140a04de52130cf496` | `d2ce1cf3bc1c5ddde4cd7107a6f7a1754fd4c5ccd86a86d8b83abd2b610ddee2` |
| `src/llama.cpp` | `0283e941ddd0ac3f8bc637a2e058336201bcd0784e1ebc697ea9bee3b2761bcd` | `bff5f8c5caf0aaa790c0e5f786b9e6e93204547df3e9a3d1ec4e1cbbfbd7c535` |
| `src/llama-model-loader.cpp` | `b856b513340e9e86ab81e2d8d110fedd07b60f508e0e4f8513690150f8efd7e1` | `286551e68357864786365daeb31088c152809a1c00d59cd34c0eeb73b08d156a` |
| `src/llama-model.cpp` | `9956da154d2a34fdb2ae627a4c70ef34f046b86c145039de754a7ad7a4b67667` | `90ef0cede3847c4e6bda87193c225f53bf383e689b73e9f11a3b67263d9f4cbd` |

At this pinned revision, the root `LICENSE` text declares MIT and says copies
or substantial portions must include its copyright and permission notice
(`mizu-fetch/b37501d2d717e5d85bee7a7008aae6aeeaa5185b22f71a608d8be6410e2a79f8`,
matching the recorded root-license hash). The captured first 4096 bytes of
`ggml/src/ggml-cpu/vec.h` contain no explicit file-level licence notice
(`mizu-fetch/9506622aa0a2ad5834a0dec9c5110efb58bb32f4bd74afb0c51760914eb11673`);
this is only a bounded observation. Neither source fact establishes selected
Kotoha bytes, patch application, build/runtime/package membership, notice
applicability to an artifact, or redistribution rights. Related attribution
and notice questions remain open; see the [archived probe
audit](archive/engine_probe.md#terms-provenance-and-notices).

Candidate source/runtime closure, applicable licences and notices, Unicode
provenance, Windows redistribution, model/capability/consent management and
quality evidence remain separate open gates; see
[`translation_route_audit.md`](translation_route_audit.md). Persistence,
consumer distribution, installability, platform support and release claims
remain disabled until their exact evidence requirements are met.
