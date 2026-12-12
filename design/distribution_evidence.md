# Distribution policy and evidence (F38)

This note defines the gates between development CI and a user-facing release. It
is evidence policy, not a release announcement, bill of materials, or claim of
product acceptance.

## Release policy

Kotoha may publish an explicitly unsigned release; Kotoha-controlled publisher
signing or notarisation credentials are not prerequisites. An unsigned release
must say that it is unsigned, identify any OS-enforced signing needed to install
it, and provide target-specific install and launch instructions that have been
verified with that release. Never claim publisher identity, normal launch,
installability, platform support, or acceptance from a signature field, build,
manifest, or CI result alone. If a signature or notarisation is claimed, verify
it independently against the exact artifact and identify exactly what was
verified.

This policy does not promote current CI outputs to releases. `tools/release_artifacts.py`
currently labels every generated output `unsigned_ci_evidence_only`, says it is
not a consumer release, and marks installability `not_verified`, platform
support and product acceptance `not_established`. A tag-triggered build has the
same boundary. Until a separately identified release artifact and user-facing
instructions meet the gates below, those outputs remain CI evidence only.

## Exact tag, source, and artifact checks

For each proposed release and each target platform, retain a checkable record
that all of the following match:

1. **Tag to source.** The tag is exactly `v<version>`, resolves to one full Git
   commit on `main`, and `<version>` matches `pubspec.yaml` after removing only
   its build-metadata suffix. The tag event's full source SHA must equal the
   resolved tag commit; record the ref, tag, and commit. A tag name or a
   successful tag-validation job without this equality is insufficient.
2. **Source to CI.** CI checked out that exact commit and tag ref. The release
   validation job and the required shared and platform validation jobs all
   passed on that same SHA. The current tag policy requires `design-contracts`,
   `flutter-tests`, `linux-portal-runtime-probe`, `release-tag`, and the
   applicable platform checks in `tools/release_artifacts.py` (including iOS
   language-field XCUI and macOS export-permission checks where required).
   A skipped, missing, or differently pinned check is not a pass.
3. **CI to release bytes.** A release must have its own manifest, not the
   current CI-only manifest. The manifest binds the exact tag ref, source SHA,
   CI run and attempt, platform, architecture, filename, byte size, and SHA-256.
   Recompute SHA-256 and size from the exact distributed file; confirm
   `SHA256SUMS` and the user disclosure agree. An archive inventory or other
   evidence is required for any claim about included files or runtime
   dependencies; the outer archive hash alone says nothing about its contents.
4. **Release to user.** Installation, first launch, and the advertised
   user-facing workflows must be tested for the exact artifact on each claimed
   target, and the published instructions must match that tested procedure.
   Capability/acceptance results must identify the shipped capabilities and
   models/engines. A skipped VoiceOver, native-panel, Keychain, or other test
   establishes no behavior for that feature; it blocks claims about the
   untested behavior, not an otherwise unrelated unsigned artifact.

The current pipeline does not yet produce a distinct unsigned-release artifact;
therefore passing these checks is a future release condition, not a claim that
there is a presently releasable package. Android installation also requires an
APK signed with a key; if user-controlled signing is the route, that step and
its consequences must be documented and verified rather than called
Kotoha-publisher signing.

## Independent release gates

Exact source and bytes are necessary, not sufficient. Keep these gates separate
and closed until evidence is tied to the same release artifact:

- Complete dependency, generated-code, plugin, helper, and runtime inventory;
  source identity and digest; applicable licence terms, notices, and permission
  to distribute. A selected notice test or a clean dependency restore is not a
  complete distribution audit.
- Actual package/runtime membership and any required platform dependencies.
  Candidate engines and models are not adopted; source-level or feasibility
  probes do not establish product inclusion, runtime closure, origin, or rights.
- Product capabilities and acceptance, including language routes, model/engine
  identity, and verified user outcomes. The current workspace is manual text
  editing, not automatic translation; model assets remain separately
  user-managed.
- Saved-format conversion, encrypted persistence, update/restore recovery,
  diagnostics, and release instructions. The current v2 export/restore path is
  in-memory; saved-storage, migration, backup/restore, and update recovery are
  not verified.

For the existing candidate-engine evidence and unresolved source/licence
questions, see [translation-route audit](translation_route_audit.md),
[model catalogue audit](model_catalogue_audit.md),
[dependency policy](specs/dependency_policy.json), and the
[archived engine-probe audit](archive/engine_probe.md). Those records do not
prove bytes or licences are present in a Kotoha release.

## Current dependency and notice evidence

`pubspec.lock` currently has 74 package records: 70 non-SDK packages and four
Flutter/Dart SDK packages. Following the root's non-dev dependencies in
`flutter pub deps --json` reaches 55 package records (52 hosted, three SDK);
the development-only closure adds 19 (18 hosted, one SDK; graph evidence:
`commands/a801692487a44f5e93420e9224d8abd7`). This is source-graph evidence
only, not proof of compiled/package membership, generated/native/provider
closure, or rights. The SDK entries are
`flutter`, `flutter_localizations`, `sky_engine`, and `flutter_test` at lock
version `0.0.0`; `flutter_test` is development-only. The 18 development-only
hosted records are `_fe_analyzer_shared` 111.0.0, `analyzer` 14.7.0,
`boolean_selector` 2.1.2, `convert` 3.1.2, `fake_async` 1.3.3, `file` 7.0.1,
`flutter_lints` 6.0.0, `glob` 2.2.0, `leak_tracker` 11.0.2,
`leak_tracker_flutter_testing` 3.0.10, `leak_tracker_testing` 3.0.2,
`lints` 6.1.0, `matcher` 0.12.20, `stack_trace` 1.12.2,
`stream_channel` 2.1.4, `test_api` 0.7.12, `vm_service` 15.4.0, and
`watcher` 1.2.1. These are the analyzer/lint/test closure, not the root's
non-dev dependency graph; generated localization and plugin code remains a
separate scope.

The CI workflow pins stable Flutter 3.47.9; the local tool reports framework
revision `c197ca5199e9ee5661e865596c9c07294dfab51c`, engine revision
`89c39edfdfae2949f6806e4a315c0c08522238b7`, and Dart 3.13.7. The SDK package
lock entries remain `0.0.0`, so this toolchain pin does not establish which
SDK/runtime files are in a product artifact. `LicenseRegistry` currently
surfaces ten entries labeled `flutter`, but no distinct entries labeled
`flutter_localizations`, `sky_engine`, or `flutter_test`. The test pins the ten
normalized `flutter` body identities (`commands/e85c725e17ee4f2cad666a379dbe9da7`);
the exact-revision root and package `LICENSE` paths have identical raw digest
`a598db94b6290ffbe10b5ecf911057b6a943351c727fdda9e5f2891d68700a20`
(`mizu-fetch/4897880dab8be494a53e636fd53cddfeeb072f6fac86142b409e72067696f78c`,
`mizu-fetch/0e03fbe35721739e3818e8fe777e6d2861ed7f79796672b4b23fe18eddd1e406`).
The normalized body digest
`d16501fab73f9cfc658e3c0697cbf92a96bf337f7d2be51c09b9473f91502c01` matches
one registry entry (`experiments/c07cbe41955e4fcfb3696de2b3562887`). This binds
one full Flutter BSD-3-Clause body and preserves the observed SDK registry
text. It does not map every SDK entry to exact source components, establish
all upstream terms, or close engine/runtime membership.

`test/licenses_test.dart` requires every non-SDK package to appear with nonempty
text in `LicenseRegistry`. For each of the 52 hosted main-closure packages, one
reviewed SHA-256 binds the package, hosted Pub URL, exact locked version and
archive SHA-256 to its normalized complete notice-body digest; the test also
checks that changing `args`'s locked version or archive digest invalidates the
record while its notice body remains unchanged. `libsodium`'s ISC notice remains
a separate pin outside the Pub lock closure. These checks establish lock/source
and surfaced-body identity only, not runtime/package membership, complete
license/exception review, or rights. The test declares `yaml` 3.1.4 directly
for standards-based lockfile parsing; this version was already locked, and the
measured graph remains 55 main / 19 dev-only packages (`commands/a801692487a44f5e93420e9224d8abd7`). `sodium`'s exact-version page
exposes complete BSD-3-Clause and ISC texts despite unknown license metadata;
do not infer its license expression or approval from that label.
`lib/l10n/README.md` binds `intl` 0.20.3's full upstream BSD-3-Clause text,
source metadata, and lockfile archive digest. Versioned Pub.dev license-page
bodies for the selected transitive packages also match the notice hashes:
`archive` 4.7.1 MIT, `csslib` 1.0.2 BSD-3-Clause, `freezed_annotation`
3.1.0 MIT, `html` 0.15.7 MIT (despite unknown license metadata),
`json_annotation` 4.12.0 BSD-3-Clause, and `posix` 6.5.4 MIT. Their archive
SHA-256 values match the exact version records in `pubspec.lock`. Exact
versioned Pub.dev records and complete license pages also cover
`path_provider_android` 2.3.1, `path_provider_foundation` 2.6.0,
`path_provider_linux` 2.2.2, `path_provider_windows` 2.3.0,
`path_provider_platform_interface` 2.1.3, `plugin_platform_interface` 2.1.8,
`cross_file` 0.3.5+2, and `jni` 1.1.2; each Pub API archive digest matches its
locked archive digest. The pages identify BSD-3-Clause terms for the
path-provider family, `plugin_platform_interface`, and `jni`. `cross_file`
metadata is unknown, but its exact-version page exposes the complete
three-clause BSD terms. Their normalized notice bodies are now pinned in the
test: `1c16df050b1d003b7ab39837586ea37d6e0dc864b2e8fe43c8ff7caceffa97e4` for
`cross_file` and the Android, Foundation, Linux, and platform-interface
path-provider packages; `b2dfea7ab0058a675a30e3bb36d3a7747546565c370128d10be6d883e117a3a2`
for the Windows path-provider and platform-interface notices; and
`53664486029b771b56c9a6809725f15a08f4dd5a5ce151eb3a3ed5a52e179141` for
`jni`. These source-level terms and notice hashes do not establish rights
approval or actual package membership in an artifact. The exact-version
process also covers `args` 2.7.0, `async` 2.13.1, `characters` 1.4.1,
`clock` 1.1.3, and `collection` 1.19.1; every Pub API archive digest matches
`pubspec.lock`. Their full versioned pages identify BSD-3-Clause terms for
`args`, `async`, `characters`, and `collection`, and Apache-2.0 for `clock`.
Their complete normalized notice digests are pinned in the test:
`df29899a60d13da8bf380129e741ef1a239cb7ee3a3fe5a802d2a1fea7670b00` for
`args`,
`4f31d21986fa3cd04dcf6b832c80b0286138171813a685b8ab12d654612a5523` for
`async` and `collection`,
`f7864e97fa9193a33ca94ac10e64c64ee64c91b2baf124a0d5c79aeee7caf452` for
`characters`, and
`0ffddef9e48f8a09aed5caf2d44f7ba1c1be2d9b8e0a6f693b1635b2d5566645` for the
full `clock` license including its appendix. The same process covers `http`
1.6.0, `http_parser` 4.1.2, `logging` 1.3.0,
`material_color_utilities` 0.13.0, and `meta` 1.18.3; each Pub API archive
digest matches `pubspec.lock`. Their full versioned pages identify BSD-3-Clause
terms for `http`, `http_parser`, `logging`, and `meta`, and Apache-2.0 for
`material_color_utilities`. The test pins normalized full-body digests
`5f14aa861adda1518a6309d8daae54147b26b4616002953934a90738d54b08c5` for
`http` and `http_parser`,
`df29899a60d13da8bf380129e741ef1a239cb7ee3a3fe5a802d2a1fea7670b00` for
`logging`,
`33d0d686f37999e6ea09b87e506102ef301f11ac76eeca1ce1a88f191f2653bb` for the
full `material_color_utilities` license and package appendix, and
`38dd2067d2d31ecdcaa3cf262bbadc70edb397fbef64206ac7d5f3f2b53b4952` for
`meta`. Both Apache-2.0 packages include the conditional NOTICE-file term;
whether either package contains a separate NOTICE remains unverified because
no source archives were inspected.

The same exact-version process covers `objective_c` 9.5.0,
`jni_flutter` 1.0.4+1, `jni_util` 1.0.0,
`code_assets` 1.2.1, `hooks` 2.0.2, `record_use` 0.6.0,
`ffi_leak_tracker` 0.1.2, and `xdg_directories` 1.1.0; each Pub API archive
digest matches `pubspec.lock`. Their complete pages classify as BSD-3-Clause;
`objective_c` and `hooks` metadata are unknown, but their full text contains
the three BSD conditions and disclaimer. The normalized notice digests are
pinned in the test: `055e8d59d98eec50f62953071daa1ae44ddfa80d43eb76e11d43b0b285656031`
for `objective_c` and `record_use`,
`d6b499d3653fc8550f3daa7bccfae1fc993a729afff69633a8c1afbb77c96c08` for
`jni_flutter` and `jni_util`,
`00c09d79ddff24537cf48ec799e4264cb5dba5123f80ac42ca7c2f32a5098f70` for
`code_assets` and `hooks`,
`59801726fc3375779531735312634ef1c2eed470cb0160daa1667dda3e519d42` for
`ffi_leak_tracker`, and the existing Flutter copyright-variant digest for
`xdg_directories`. These source-level terms and notice hashes still do not
establish rights approval or actual package membership in an artifact. The
remaining hosted main-closure records are now pinned too: `package_config`
2.2.0, `path` 1.9.1, `platform` 3.2.0, `pub_semver` 2.2.1, `source_span`
1.10.2, `string_scanner` 1.4.1, `term_glyph` 1.2.2, `typed_data` 1.4.0,
`vector_math` 2.4.0, `web` 1.1.2, and `yaml` 3.1.4. Each exact-version Pub API
archive digest matches the lock entry. Their full pages classify the first ten
as BSD-3-Clause and `yaml` as MIT; `vector_math`'s page metadata is unknown,
but its full text contains the BSD-3-Clause terms. These source-text pins do
not establish distribution membership, rights, or SDK/native/runtime closure.

For `archive` 4.7.1, package archive SHA-256
`2fda90592c0afd219c5e285618a98da835cd10df38372666093d25dfe457a2d0` matches
both `pubspec.lock` and the Pub.dev version API. Its full MIT license body
and upstream `LICENSE-other.md` body are pinned in the notice test; the latter
comes from tag commit `e97951d48d2d19309be87b17d4ef4d2d74994d7d` (raw SHA-256
`b8861b258b8eedd1605f5203b0f51e8022c5c156cb97da1c465e4e355672738b`; its
normalized body digest is pinned in the test). That file gives
permissive terms for zlib.js, JCraft JZlib, bzip2 1.0.6, zlib-ng CRC32, and
Zstandard/xxh64 1.5.7. The short zlib.js attribution omitted its full MIT
conditions, so Kotoha now adds the complete upstream `LICENSE` text,
identical at zlib.js tags 0.1.0 and 0.3.1, as a separate accessible notice
(raw SHA-256
`131afe3f7bdce1698beb292fb8de1a968de01bce876122a60ef5db230471c866`). The
archive notice does not name the exact zlib.js-derived source revision, so
that code provenance remains open.

The test verifies accessible package notices and binds all 52 hosted main-
closure body digests to exact lock identities, alongside the ten observed
Flutter SDK registry body identities. These hashes do not establish complete
term/exception review, rights approval, actual artifact/runtime membership, or
SDK/native/platform-provider closure. Tracked generated registrants declare
Android `jni` and `jni_flutter`, macOS `file_selector_macos`, and Windows
`file_selector_windows` plus `jni` as an FFI plugin; the tracked iOS
Objective-C registrant is empty. A local offline Pub-plugin manifest also lists
`path_provider_android`, `path_provider_foundation`, `path_provider_windows`,
and `path_provider_linux` as `native_build: false`, with the Android variant
depending on `jni` and `jni_flutter`; that generated manifest is not tracked
(`commands/10c76729678b4739a0739572b2f2dc31`).
Android settings declare Flutter plugin loader 1.0.0, AGP 9.1.0, and Kotlin
2.4.0. There is no tracked `Podfile`, `Podfile.lock`, or Gradle dependency lock,
and the iOS/macOS generated SwiftPM manifests are ephemeral; native resolved
identities, complete terms, and artifact membership remain unbound.

## Latest CI observation and Android follow-up

A newer exact CI run used publication
`f1710291933e00329d2c62cfd6fe38ccc78058f8bb5a42e71bf6aaf8ce1303a`, source
SHA `c65bad19119e03c32b11db661cace6959680cc31`, and run `48941000668`.
The receipt-pinned status (`vcs-read/dafd17b712cf4f2abf4a75b703436f4c`)
records Android debug, Flutter, Design, Linux portal, and Windows debug success;
macOS debug/export-permission and iOS simulator/XCUI checks were still queued
at that observation. The fixed Android stage summary reports build and emulator
boot success (`vcs-read/3c4bd3de779746a9b79834c8d1a953d0`); its existing
instrumentation summary reports 40 passed, zero failed or skipped, including
`safe-path-length-depth-bounds` (`vcs-read/96ad6047e3d548d1a0a25f48a9472081`),
and its protected-key summary reports five passed (`vcs-read/351522fa403e4e10ad09730c7e972543`).
This verifies those named cases on the CI emulator only. It does not establish
filesystem `PATH_MAX`, arbitrary SAF-provider behavior, artifact membership,
installability, support, product acceptance, or release readiness. The run was
not complete when observed; it does not supersede the fully completed CI and
artifact evidence below.

The latest fully completed workflow run used publication
`cffe30eae2b61c2d5a049f2b5f743616acd508ac9d76e1bfdb14eefc27f29d39`, source
SHA `f3712b209efa0952cc987a1e839545c12cc83ad6`, and run `48924133450`. The
receipt-pinned status (`vcs-read/9675b40e806a4ee7baec51875c08d9e3`) records
success for Android debug, Flutter tests, Design, Linux portal, iOS simulator
and language-field XCUI, Windows debug, both macOS permission checks, and all
four unsigned CI artifact jobs; release-tag validation was skipped. The
sanitized Android instrumentation summary reports 40 passed, zero failed, zero
skipped, including `index-migration-journal-recovery`
(`vcs-read/79e5f7532e974c2ca0debba4fe9941db`). These are CI results only: the
unsigned jobs do not establish artifact/package membership, rights,
installability, support, user acceptance, or release readiness. The strict
macOS release hold remains, and no package ZIP contents were inspected.

The separate Android protected-key summary reports five named cases passed,
zero failed, and zero skipped (`vcs-read/633c985635eb4a20a8a4dfcaa4f8e998`);
this is evidence only for those cases. The complete artifact inventory
(`vcs-read/fc1051547a10402f9c185a6d4e19445c`) lists an Android APK plus iOS,
macOS, and Windows bundles. For each, the manifest hash is repeated in `SHA256SUMS` and disclosure, and the
manifest size matches the inventory entry:

| CI artifact | SHA-256 in manifest/sums/disclosure | Size (bytes) | Manifest / sums / disclosure |
| --- | --- | ---: | --- |
| Android APK | `aea98fa8ba402e5e5a7e5e8c1f3628a20767b6317f50ef252d1e9df9061b26f1` | 54,367,049 | `vcs-read/7e8d9f39261245b4952d46bd6254d66c`, `vcs-read/8033f61f07fa43c7b844e2879874b916`, `vcs-read/878a72867dd74577bd81400f90acae18` |
| iOS arm64 bundle | `b27ee12c73f3915b39cd8061c2be5301c0f47113df63675d1db24c7e4eb4d7bc` | 7,331,742 | `vcs-read/85e13dd4f584463983e56072d7a5077f`, `vcs-read/6bb367d6bbb34f1783b2a5a6b8605ee6`, `vcs-read/0ce0c09e2378478f83f1037ea8d0adad` |
| macOS x86_64/arm64 bundle | `3aede9271baa6dc1227a87673eb83c85ee94186f4b457749fa455a18f1a7fe1b` | 18,413,684 | `vcs-read/ceeb59dc050e4de0ba71823ceee988f0`, `vcs-read/95728819b67f447db5a49eaa6dd2e9ab`, `vcs-read/56c37fe49c50463ea626d92b76f39da6` |
| Windows x86_64 bundle | `b3c8a30a65be2f442d86a6ab9689403bad39e19f49ab443213107ff707a6a6f7` | 12,494,135 | `vcs-read/f838328bc4fe4ae099decee03f557973`, `vcs-read/0e18b05b46f842cda332ae172354ca8d`, `vcs-read/c07e68bafc824c82977f5db78a371632` |

Each manifest declares `unsigned_ci_evidence_only`, binds run `48924133450`
attempt 1 to `refs/heads/mizu` and source SHA
`f3712b209efa0952cc987a1e839545c12cc83ad6`, and says installability is not
verified and support/acceptance are not established; the macOS manifest also
says not notarized. These are metadata consistency checks, not artifact-byte
verification: no APK/ZIP contents were read or rehashed, so byte integrity,
package/runtime membership, rights, installability, support, acceptance, and
release readiness remain unestablished.

### Earlier CI and artifact evidence

Publication `1fed1d13fc568b876fcf6b0afd1cc6a39903627ddb03a28d0882c1e264810f0`,
source SHA `7b8e0284e8165841fcb3f54d579c1fefd9c22dda`, CI run `48906292581`,
used branch ref `refs/heads/mizu`; release-tag validation was skipped. The
exact status records the Android debug-build job failed while the Design,
Flutter, Linux, iOS, macOS, and Windows jobs completed successfully
(`vcs-read/eba5991a99f64a1aa40e653df4946d30`).

The Android build and emulator setup stages succeeded, and the instrumentation
summary reports 39 passed, one failed, and no skipped cases. The failing case is
`index-migration-journal-recovery`; the run therefore confirms that the earlier
`FileDescriptor` test-compilation error is gone, but it does not make Android
instrumentation pass. The retained summary and log expose no failing assertion
or stack trace, so this separate behavior failure remains open
(`vcs-read/d864ed558b8d4786b492fcdaf4b219d4`,
`vcs-read/81e3d76dbe754434b83d915f901b5c31`,
`vcs-read/859072eeac5b45798e99afbc4437c991`).

The unsigned iOS, macOS, and Windows artifact jobs succeeded. Their manifests
and `SHA256SUMS` agree on the recorded hash, their user disclosures repeat it,
and the manifest sizes match the artifact inventory. These are metadata
consistency checks only; the ZIP bytes were not read or rehashed. Each manifest
identifies its output as `unsigned_ci_evidence_only`, binds it to the same run,
branch, and source SHA, and states that installability is unverified and
platform support and product acceptance are not established. The disclosures
say these CI artifacts are not consumer releases:

- iOS arm64: SHA-256
  `5ce17944b31f828d1a380562d17f9d448e567c64c0de26cf3888fc8940989699`,
  7,330,486 bytes (`vcs-read/7a57a5fdf1004734837a6cbc9601000e`,
  `vcs-read/0b93ad68d972471295d7b55d756c287a`,
  `vcs-read/1eabb64206434a8193ac9ec96f5b7325`).
- macOS x86_64/arm64: SHA-256
  `aab63ffbeafc56628dd25b193d1aab12aff4ea709593037c223a405b7ce7424c`,
  18,412,631 bytes; it is unsigned and not notarized
  (`vcs-read/e6b954c16a2b4047aaf884589000b829`,
  `vcs-read/0c43267791f341cda5d61e58e999f721`,
  `vcs-read/7ff6ac05e3154d908f6e153e196f74ba`).
- Windows x86_64: SHA-256
  `7f2e2ce28e6668a2244bcda30e4b83b1ce138403e51239348160d982ce45d7d0`,
  12,493,023 bytes (`vcs-read/2129b47c3aef4195aa79ebed00ac9ca2`,
  `vcs-read/717398291f914ebdb7aea24343a6dbf5`,
  `vcs-read/014233e131084b2ca8763d01402dc18f`).

The complete artifact inventory for this run has no Android artifact. The
macOS fixed-schema signature diagnostics report successful cleanup of 12
ad-hoc signatures and successful unsigned verification
(`vcs-read/f28ec13bb6f640f89e2a5517799b51c7`,
`vcs-read/bfbd412cc7a44d78ab34b7104b9301f6`); they do not identify a unique
allowlisted build-input match. Preserve the strict macOS release hold. No
manifest, cleanup count, CI success, or signature field establishes rights,
package/runtime closure, normal launch, installability, support, acceptance,
or release readiness.

A newer exact run used publication
`4261ad67e81289fff0841b016769223068dfe07ebf74e41c64cba0ee9bed77f8`, source
SHA `cf6c79db0dfdfa6f46bceba24dffdae9d8f54b77`, and CI run `48919260460`.
At the receipt-pinned status read (`vcs-read/73f64d6ff1384ca6a5cdec77665404bd`),
Design, Flutter, Linux portal, both macOS export-permission checks, the macOS
debug build, iOS language-field XCUI, and Windows debug build succeeded; the
Android debug build failed and iOS debug/simulator tests remained in progress.
This earlier run was not complete at that observation and is superseded by
`48924133450`, whose completed status and Android outcome are recorded above.

The sanitized Android outcome artifact reports 39 passed, one failed
(`index-migration-journal-recovery`) at test source line 1475
(`vcs-read/74780bd6c3ed4d4fb1458f31d74bfc62`). That line seeds a legacy package
before the test creates its `model-packages` directory: `StorageFixture` creates
the private root but not the store; `createPackageMetadata` requires the
parent directory for `target.mkdir()`, while the first `listStored` operation
creates it only afterward. This source evidence points to a test-fixture
precondition failure before migration assertions, not a reproduced product
journal-recovery defect. Commit `5fef751` creates the legacy store directory
before seeding and leaves all assertions unchanged. On published SHA
`f3712b209efa0952cc987a1e839545c12cc83ad6` (publication
`cffe30eae2b61c2d5a049f2b5f743616acd508ac9d76e1bfdb14eefc27f29d39`), exact CI
run `48924133450` passed Android debug build; the sanitized existing
instrumentation summary reports 40 passed, zero failed, zero skipped, including
`index-migration-journal-recovery` (`vcs-read/fe8fde7645b049abb819c7df51dd7973`,
`vcs-read/79e5f7532e974c2ca0debba4fe9941db`). The later receipt-pinned status
shows the unsigned CI artifact jobs succeeded and release-tag validation was
skipped; neither fact proves a consumer release. The local sandbox has no
Android SDK/adb; no package or archive contents or raw CI logs were inspected.
