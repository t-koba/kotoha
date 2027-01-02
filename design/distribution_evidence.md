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
labels every generated output `unsigned_ci_evidence_only`, says it is not a
consumer release, and marks installability `not_verified`, platform support
and product acceptance `not_established`. For macOS this means no publisher
identity, not necessarily no code signature: a platform-generated ad-hoc
signature may be present. A tag-triggered build has the same boundary. Until a
separately identified release artifact and user-facing instructions meet the
gates below, those outputs remain CI evidence only.

## CI signature contract

Both Apple evidence checks preserve the bundle and accept only code objects
that are unsigned or
whose `codesign` metadata explicitly says `Signature=adhoc` and
`TeamIdentifier=not set`, with no `Authority` field. Any publisher authority,
team identity, other signature, ambiguous metadata, or inspection failure is a
failure. Apple describes an ad-hoc signature as sealed without a signing
identity ([Apple Developer Documentation](https://developer.apple.com/documentation/security/seccodesignatureflags/adhoc)). This check establishes only the absence of publisher identity, not package integrity, notarisation, installability, or normal launch.
The iOS and macOS manifests' schema 8 `signing_status` is `unsigned_or_adhoc`
and their `signing_identity` is `none`; the disclosure says that explicitly.
CI does not remove ad-hoc signatures from either Apple bundle.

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
  PLaMo 3 Translate 0.8B Q4_K_M is the selected personal-use product model;
  users supply it locally and Kotoha does not bundle or redistribute its weights.
  The current Android app profile offers only that exact user-local package for
  English ↔ Japanese; inference is local and uses no remote translation service.
  The default app keeps `flutter.minSdkVersion` and the manual-workspace ABIs.
  Its API-35 native translation runtime is built only for `arm64-v8a` and
  `x86_64`; a native capability probe gates both the app policy and job entry
  point, so the manual workspace remains installable where translation is not
  supported. This product configuration does not establish complete dependency
  closure or release distribution rights.
  The exact ordinary Android APK below is a historical pre-profile artifact
  from run `52524578382`, source
  SHA `fa8224590f5a25525091b25e4eee593e0cfea8ba`. Its manifest
  (`vcs-read/652f983690924be782b0f021e4bb178e`) binds
  `kotoha-android-fa8224590f5a25525091b25e4eee593e0cfea8ba-attempt-1-unsigned.apk`,
  63,299,125 bytes, SHA-256
  `df143b20b51bae99493ff3e13fab2a0fbaeb7ecb4a66c55b85d70fdf4454bdd7`; the
  separate `SHA256SUMS` agrees (`vcs-read/4516bb427ba24511861fb7b7e3dba3cc`).
  It is explicitly `unsigned_ci_evidence_only`, unsigned with no signing
  identity, not a consumer release, not install-verified, and has platform
  support and product acceptance `not_established` (`vcs-read/ee57c29d01994bfe88739a36192bb666`).
  The manifest enumerates `libapp.so`, `libdartjni.so`, `libflutter.so`, and
  `libsodium.so` for `arm64-v8a`, `armeabi-v7a`, and `x86_64`, with no
  `libkotoha_android_runtime.so`. This ordinary APK cannot deliver local
  translation and is not an eligible translation-release candidate. Its
  missing runtime describes that older source revision only; it does not
  describe the current Android build configuration. The earlier opt-in evidence
  APK is a test artifact, not a release substitute.
  The manifest lists the committed license assets, including the llama.cpp
  MIT notice, but the same run's Android POM report still marks
  `com.google.guava:listenablefuture:1.0` ambiguous and four Flutter engine
  artifacts missing (`vcs-read/64e90f59874d4409afa2d9086c51ca44`). These are
  Android/Flutter package-level metadata rows, not entries in the selected
  native runtime's `DT_NEEDED` list; the Flutter engine libraries remain
  separate packaged components. Neither the POM rows nor the ELF link record
  settle their app-level notice and distribution review. This exact APK has no
  release-specific manifest, verified install/
  launch, or matching user instructions; it cannot ship as a translation
  release. The evidence workflow checked that the runtime `.so` existed for
  `arm64-v8a` and `x86_64`, then wrote a deterministic, metadata-only inventory
  bound to
  that APK digest, source SHA, and CI run/attempt. Current Android debug and
  unsigned-release checks require those exact runtime ABIs, a manifest minSdk
  below API 35, and the retained ARMv7 Flutter library for manual-workspace
  installability. They establish packaged configuration, not a physical-device
  installation or broader translation support claim. New exact-artifact evidence
  must be bound to the updated source before any release claim.
  Both APK workflows run the same [16 KB alignment preflight](https://developer.android.com/guide/practices/page-sizes):
  check 64-bit ELF load alignment and RELRO boundaries, then check ZIP
  alignment with SDK `zipalign -c -P 16 4`. It is not a 16 KB device execution
  test.
  Both this inventory and the unsigned release manifest check that the APK
  contains exactly the committed `assets/licenses/` files, byte for byte.
  `android-evidence-runtime-apk-inventory` schema 8 records each packaged
  `lib/<abi>/*.so` member's ordered direct ELF `DT_NEEDED` names and build ID
  when present. The Kotoha runtime additionally matches its build ID and dependency
  list to the CMake link output across stripping. This is direct-import
  evidence only, not transitive dependency closure or proof that a name resolves
  to a packaged or system library on a device. The inventory also records
  NDK/compiler identities, archive digests/extractions and per-ABI
  retained-section summaries. Unique selected NDK archive members carry byte
  size and SHA-256; duplicate names remain ambiguous. CMake/Ninja provenance
  records root-relative Kotoha, pinned llama.cpp, generated-build and NDK
  source/header identities, selected project object hashes, compile-entry
  hashes and the Ninja tool hash. Raw readelf output, commands, host paths, maps, sections, symbols and binaries
  stay on the runner. Schema 8 also records NDK-relative
  archive paths and Git blob SHA-1 IDs for comparison with public Git trees;
  SHA-256 remains the integrity digest, and a Git object match does not
  establish notice applicability or distribution rights.

  The earlier schema-6 artifact from CI run `52611127775` on published SHA
  `55b46b190c7ea2285cafabccd97e01911156d9eb` is
  `android-evidence-runtime-apk-inventory-1/android-evidence-runtime-apk-inventory.json`
  (`vcs-read/f4fa00412a4342c1865e5495a67d6b1a`). It binds the opt-in
  `app-debug.apk` (175,582,681 bytes, SHA-256
  `5f2a93bcb5a956f6d59b0d45b7a76fb09af9410f73cd96551bb1a126ca94021a`); the
  metadata-only report is 12,379,022 bytes with SHA-256
  `280ea59b5d4904ec528e59e1057c4ebade6a25b7992c6546c7f11c81fe942e64`.
  Its `libggml-cpu.a` entry records 12/16 members, including duplicate
  `repack.cpp.o` and `quants.c.o` names. Project-object basenames were resolved
  only by complete LLD extraction counts or unique symbol ownership; unresolved
  mappings fail closed in that provenance field; the report still
  aggregates retained sections by name.
  The exact schema-8 APK inventory from CI run `52688885818`, attempt `1`, on
  published SHA `d406efceea713615a2773f3f4cfd91e9d3014883` binds
  `app-debug.apk` (175,582,681 bytes, SHA-256
  `a6e95e97bd7064db5ef15b2aeeb6559c4ea21c33db606b8dcc2398902703b88c`). Its
  12,382,510-byte metadata report records schema 8, the source SHA and run ID
  (`vcs-read/b5da4831029c41f7abcc8ea766f5aa73`,
  `vcs-read/6c262d2f432b4bd5a3bac0971c347105`). It records ordered direct
  ELF `DT_NEEDED` names and the build ID when present for each packaged
  `lib/<abi>/*.so`, closing schema 7's per-DSO direct-import inventory gap.
  This is not transitive dependency closure or proof of device resolution.

  The exact NDK r28c [prebuilt tag](https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+/refs/tags/ndk-r28c/clang-r530567e/)
  says LLVM 19.0.1 based on `r530567e`; its `BUILD_INFO` pins
  `toolchain/llvm_android` `e727bfb014bd436f581a66a450c939a6983a1fc3` and
  `toolchain/llvm-project` `97a699bf4812a18fb657c2779f5296a4ab2694d2`.
  `clang_source_info.md` records base LLVM `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`
  and 51 patches (receipts `e4ec8707cd4b18431dffa5e1b6a800d3615f32f087bccb6f80da3052bbe3715b`,
  `876fbb212d5e85c6c89a4c9931d72724f7a7eb319411cb4b648c874ecaa46a27`,
  `53688c19d6c5747c3c6fca84f6e3c5a73321901aa57564d10c6e36aa6dfd48c7`).
  The exact schema-7 inventory from CI run `52627991676`, attempt `1`, on
  published SHA `d716e73f489f36394508f163300214c18a74bc97` records
  `app-debug.apk` (175,582,681 bytes; SHA-256
  `1e6c961e9969781e8cb4b043de80595c4414b6ebc51a88c7ba00503e015d0495`). The
  metadata-only report is 12,380,740 bytes with SHA-256
  `be8d3bd240a41892c5c13787015453f47577d2a09a97290aba677e31a2d67468`;
  the exact Android evidence-runtime check passed (`vcs-read/5b19a8ed6c1646e8aa96f271044c7e45`,
  `vcs-read/4e3e083d52db40b3b9c4a07419eba615`,
  `vcs-read/8ecda9d0ac4a441cae555d536dc47333`,
  `vcs-read/34346b67882241de8a316e548c5e524e`,
  `vcs-read/cfdc9bacbe2d4c9f8068a25d72a8f558`,
  `vcs-read/0781dfb203a74733b839518b0793bffd`,
  `vcs-read/b47a27c3d1d04a70aca3d637b13da060`). Its schema-7 Git blob IDs
  match the corresponding exact NDK r28c Gitiles tree entries for all four
  selected archives in both packaged ABIs:

  | ABI | NDK archive | Archive SHA-256 | r28c Git blob |
  | --- | --- | --- | --- |
  | arm64-v8a | `libc++_static.a` | `111648eb99781b8a734f3557aa1bd1efbd875af6b35b545eae1d89d75cd41b2a` | `18e2722bbca26e745a811330fe958445520a9b0d` |
  | arm64-v8a | `libc++abi.a` | `da34de171d83e7e9fb0d7b99ce9b0ac88ce5368dd3b581efe13971ef6152edbe` | `7d146fdfdb427347785c805254d0297f80a4f650` |
  | arm64-v8a | `libclang_rt.builtins-aarch64-android.a` | `9c94855d5c2e6db3797dc4b45fc4122927bd508944ac8ca4f4519c68a58f2ab1` | `fade037a86c0244579a5ebbfc8af25f302c12f90` |
  | arm64-v8a | `libunwind.a` | `cee1176cb585dbd90891470f8c40ae913922515edb225698d819290fc0132787` | `add6a8647fa1c1c317a6e9c8004fd2d184ecc613` |
  | x86_64 | `libc++_static.a` | `893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099` | `b5416bc9c2e386d7f0c4561d8cca99d397cda14f` |
  | x86_64 | `libc++abi.a` | `11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c` | `dab6da029cdfac8c822954bd4be98e3dfcbcb896` |
  | x86_64 | `libclang_rt.builtins-x86_64-android.a` | `82419d3e4735288342b2042c7418c3f49e352a721f43ce3966918a835580326a` | `b681ebb13e6c285dc6516496817c68bed2e410ba` |
  | x86_64 | `libunwind.a` | `a1d9a8a7242c22c32c1ce57108f2c4f6687f4af5c0526b207e394f2099e8482a` | `8150ca0f28c986030276ba92bf1808c4691f73a9` |

  The public tree entries use `aarch64` for APK ABI `arm64-v8a` and are under
  `android_libc++/ndk/<arch>/lib`, `runtimes_ndk_cxx`, and
  `runtimes_ndk_cxx/<arch>` (Gitiles tree receipts
  `4cba9d4dda2a77cb78cd218875df16445fa1a50859324376c1123684d6048eb7`,
  `cdde56ad7de7b6980915cd975df209c9e188ea9be75d727018da8d236bd3dfdf`,
  `e48ff6054c6559020b25267c62b245c84922b15b3b755ce4d93bd452b7e99286`,
  `42a5b6c8db88d6dd79f02c07a23365bd87ba8a9c2a3918358572982cb257e74d`,
  `e7e75175f2e9d5dea42536436eb5efc4002645e7ed8a4318974605a12b03807f`). The
  local Git blob IDs and upstream tree IDs now establish matching Git object
  identities for all eight selected archives, including both `libc++_static.a`
  files; they do not establish the
  applicability or sufficiency of notices, complete dependency/runtime
  closure, distribution rights, installability, product support, or release
  acceptance.

  The earlier r28 package snapshot is version-mismatched: its `source.properties`
  says `28.0.13004108`, while the runtime inventory records NDK
  `28.2.13676358`. The official [NDK r28c release](https://github.com/android/ndk/releases/tag/r28c)
  identifies `28.2.13676358`; the source-tree root [NOTICE](https://android.googlesource.com/platform/ndk/+/refs/tags/ndk-r28c/NOTICE)
  is 577-byte AOSP Apache boilerplate (receipt
  `04d6a818aa89244a3ee1145fa56fd0d613da70659eb8f038bde405f3e887b9b2`). The
  exact prebuilt `NOTICE` starts with Apache 2.0 and LLVM Exceptions (receipt
  `52f05d02dc1eda2c69bf1a9a63d61b640180fcf479f6852ad8726ce6d708a25c`); it also
  explicitly describes `compiler_rt` as dual-licensed under the University of
  Illinois/NCSA BSD-like and MIT terms (`vcs-read/f82b7be22b504047b5360e97fd8e87ef`,
  with the bounded capture listed by `vcs-read/a7c7f518cf4447638a716bfed6b305bb`).
  This is upstream package-level notice text, not by itself proof of the
  applicable terms or notice closure for the actual runtime. The [dependency
  policy](specs/dependency_policy.json) records exact archive source/digest
  identity per dependency; object-to-source/patch attribution is additional
  provenance, not a separate distribution gate. The full Android runtime
  dependency/notice closure, system-library resolution, distribution scope
  and release acceptance remain open. The same NDK `NOTICE` includes an
  Intel OpenMP Runtime grant, but Kotoha forces `GGML_OPENMP=OFF` and the
  exact link inventory records the four selected LLVM runtime archives without
  `libomp`; it is not an identified dependency in this configuration. Recheck
  if the backend or link inventory changes.
  The schema-7 evidence-runtime artifact also records selected
  `libc++_static.a` members and separate `libflutter.so` and `libdartjni.so`
  libraries. The [NDK C++ runtime
  guidance](https://developer.android.com/ndk/guides/cpp-support) advises a
  shared runtime for apps with multiple shared libraries. The Android
  evidence-runtime CI log identifies Flutter 3.47.9 (`vcs-read/afa71dfff8674ad8a860f6a3dbae0c33`).
  That source tag defines a libc++ source set, sets `_LIBCPP_ABI_NAMESPACE` to
  `__fl`, and hides libc++abi symbols ([configuration](https://github.com/flutter/flutter/blob/3.47.9/engine/src/flutter/build/secondary/flutter/third_party/libcxx/config/__config_site),
  [libc++ target](https://github.com/flutter/flutter/blob/3.47.9/engine/src/flutter/build/secondary/flutter/third_party/libcxx/BUILD.gn),
  [libc++abi target](https://github.com/flutter/flutter/blob/3.47.9/engine/src/flutter/build/secondary/flutter/third_party/libcxxabi/BUILD.gn);
  receipts `92bbe058f3b6ead60ff3504386f98608f29db9f1c21fcd4dd960af4d71a7e42b`,
  `ec5ee70ea453fa88af9caff1d14247ffaba108b3a8c97edad95cadc842208c4c`,
  `267fa3620a5c4f8ef1c8b5f2ac326c66d0c395fde417031b49f5c89a42faa178`). This
  is source-level evidence of an engine-owned namespaced libc++ configuration,
  not direct proof of the exact stripped `libflutter.so` symbols. The same CI
  log resolves `jni` 1.1.2; its CMake target builds `libdartjni.so` from C-only
  sources and declares `LANGUAGES C` ([source](https://github.com/dart-lang/native/blob/jni-v1.1.2/pkgs/jni/src/CMakeLists.txt),
  receipt `4ab61f96a0ae4b32b1b43f0c499497ef007398bd7e7c06dae65fe10a67b1dd56`).
  The Vulkan validation layer's runtime composition and cross-library C++
  ownership remain unestablished. The package-level static-runtime
  compatibility question therefore remains unresolved, not a demonstrated
  defect, license finding, or release authorization.

  The historical schema-4 artifact from CI run `51934737403`, attempt `1`, source
  SHA `099881eba5309f3a98cddec3451d88f7d7a862fc`, is
  `android-evidence-runtime-apk-inventory-1/android-evidence-runtime-apk-inventory.json`.
  It reports `app-debug.apk` at 175,513,173 bytes with SHA-256
  `522ecd3f3c398c54b417050e5ff2a7273b128a1bb2eed62ec8a9a6e055a56be5`, and
  includes separate retained-section summaries for `arm64-v8a` and `x86_64`.
  The exact Android evidence-runtime and design-contract checks passed on this
  SHA (`vcs-read/3c305eba4bf6499f8e5540fd41373449`). The VCS adapter reports
  the inventory as 11,471,764 bytes with whole-file SHA-256
  `8fc0814b1bf19f4395ccf66e6c02d3f39ecee3427cdae26d8dc5b4eb3318f2d3`
  (`vcs-read/00afd2fce94448e9800a357d9f5f05d8`,
  `vcs-read/8039a01e26cf458390805c29012d81ca`). This artifact remains CI-only;
  its own limitations exclude complete native dependency and notice closure.

  API 35 emulator run `51887005253` (SHA `b04a694f0d95d52acd86bfed4d45c76c224c1e3c`)
  passed DocumentsUI selection, private copy, reactivation and offline PLaMo
  workspace translation from that copy. This is historical single-emulator
  evidence, not a quality, physical-device-capacity or release claim. Its
  source revision used an opt-in debug target; it does not describe the current
  ordinary Android build, whose API-35 `arm64-v8a` and `x86_64` runtime
  configuration is recorded in the [translation-route audit](translation_route_audit.md).
  That historical target referenced the pinned llama.cpp source, whose upstream
  top-level `LICENSE` is MIT; `assets/licenses/llama.cpp-MIT.txt`
  is declared in `pubspec.yaml` and registered with `LicenseRegistry`. The
  [JSON, Abseil and LLVM notices](translation_route_audit.md), model-use decision
  and llama.cpp notice do not establish the selected
  runtime's complete native-member closure, applicable notices, origins, or
  distribution rights. This is not release evidence.
- Product capabilities and acceptance, including language routes, model/engine
  identity and verified user outcomes. The workspace provides manual editing;
  supported Android API-35 `arm64-v8a` and `x86_64` builds also offer local
  English ↔ Japanese translation with the exact user-supplied PLaMo package,
  after terms acceptance and separate per-session runtime consent. The app
  neither bundles nor downloads model weights. On iOS, selected audio files and
  videos with exactly one audio track use OS-provided Apple Speech; on macOS,
  selected audio files use the same on-device-only framework. Users can import
  plain transcript text or an editable WebVTT source built from final segment
  timings within 16 MiB and 300-second limits. The
  iOS video native tests still need exact published CI, and macOS native build
  and Speech evidence remain pending. These constrained routes do not establish
  general quality, physical-device support or release-artifact acceptance.
  Other translation routes and directions, live capture and other
  OS-recognition integrations remain unavailable or unadopted pending their own
  evidence.
- Saved-format support, encrypted persistence, update/restore recovery,
  diagnostics, and release instructions. The current v4 export/restore path is
  in-memory; saved-storage, backup/restore, and update recovery are
  not verified.
- Store submission requirements, which are external and versioned. Google Play
  requires new apps and app updates to target Android 16 (API 36) since
  2026-08-31. The pinned Flutter 3.47.9 Gradle plugin already declares
  `targetSdkVersion = 36` (and the project overrides no SDK level), so no
  target-SDK change is planned; the manifest of the built AAB/APK stays the
  authoritative check, and no submission has been made or measured.

For the existing candidate-engine evidence and unresolved source/licence
questions, see [translation-route audit](translation_route_audit.md),
[model catalogue audit](model_catalogue_audit.md),
[dependency policy](specs/dependency_policy.json), and the
[archived engine-probe audit](archive/engine_probe.md). Those records do not
prove bytes or licences are present in a Kotoha release.

## Current dependency and notice evidence

`pubspec.lock` has 80 package records: 73 hosted and seven Flutter/Dart SDK
packages. Following non-dev edges in `.dart_tool/package_graph.json` reaches
55 records (52 hosted, three SDK); development adds 25 (21 hosted, four SDK;
`commands/336d1de0b79d4cc8b52b926c443c0d26`). This is source-graph evidence
only, not proof of compiled/package membership, generated/native/provider
closure, or rights. The main SDK entries are `flutter`, `flutter_localizations`
and `sky_engine`; `flutter_test`, `integration_test`, `flutter_driver` and
`fuchsia_remote_debug_protocol` are development-only. The 21 development-only
hosted records are `_fe_analyzer_shared` 111.0.0, `analyzer` 14.7.0,
`boolean_selector` 2.1.2, `convert` 3.1.2, `fake_async` 1.3.3, `file` 7.0.1,
`flutter_lints` 6.0.0, `glob` 2.2.0, `leak_tracker` 11.0.2,
`leak_tracker_flutter_testing` 3.0.10, `leak_tracker_testing` 3.0.2,
`lints` 6.1.0, `matcher` 0.12.20, `process` 5.0.6, `stack_trace` 1.12.2,
`stream_channel` 2.1.4, `sync_http` 0.3.1, `test_api` 0.7.12, `vm_service` 15.4.0,
`watcher` 1.2.1 and `webdriver` 3.1.0. These are the analyzer/lint/test closure, not the root's
non-dev dependency graph; generated localization and plugin code remains a
separate scope.

`tools/notice_reviews.json` records 80 reviewed hosted-package fingerprints and a
59-name `mainHosted` closure. `test/licenses_test.dart` compares the resolved
main non-dev closure with that set, so a development-only package entering the
main closure fails until reviewed. The DOCX import's `xml` 6.6.1 and
`petitparser` 7.0.2 are MIT; the PDF import uses `pdf_cos`, `pdf_document` and
`pdf_graphics` 16.6.0 (Apache-2.0), `bidi` 3.0.1 (MIT), and `image` 4.14.0
(MIT package body, with ported-source terms in
`assets/licenses/image-4.14.0-LICENSE-other.md`).

The CI workflow pins stable Flutter 3.47.9; the local tool reports framework
revision `c197ca5199e9ee5661e865596c9c07294dfab51c`, engine revision
`89c39edfdfae2949f6806e4a315c0c08522238b7`, and Dart 3.13.7. The SDK package
lock entries remain `0.0.0`, so this toolchain pin does not establish which
SDK/runtime files are in a product artifact. `LicenseRegistry` currently
surfaces ten entries labeled `flutter`, but no distinct entries for the
other six SDK names (`commands/a1564d27b4ed484c834f125c2ca71aeb`). The test pins the ten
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

For the 21 development-only hosted packages, each normalized root `LICENSE`
matched exactly one `NOTICES.Z` body. No separate NOTICE or companion license
file was found. For `integration_test`’s hosted additions, the actual archive
SHA-256 values matched the lock: `process` and `sync_http` carry BSD-3-Clause
(Dart project authors, 2013 and 2017 respectively), `webdriver` Apache-2.0.
The complete archive texts match the generated bodies; the registry test
verified all reviewed fingerprints without supplemental assets for these three
(`commands/892cc7d9835844bfb117d080474ececc`). For the other 18, cache
archive-hash records matched the lock (`commands/b087cb02e0b14ae5b927833a351f878c`).
In total, 19 bodies are BSD-3-Clause (retain copyright, conditions and
disclaimer; no endorsement). `fake_async` and `webdriver` carry Apache-2.0
including the appendix: supply the license, mark modified files and preserve
applicable source and NOTICE attributions (`commands/9dc304ee22334de2b2755453cc0fe4d5`,
`commands/892cc7d9835844bfb117d080474ececc`). This does not cover all source
headers: `leak_tracker`'s `_connection.dart`, `_util.dart` and `_formatting.dart`
credit The Chromium Authors (2022/2023), unlike its Dart package notice
(`commands/306b7d64e0bd41fcb69e7c17d1f78cd9`). Reassess supplemental
attribution if distributing that code.

`test/licenses_test.dart` checks resolved graph names and versions against the
lockfile and requires exactly one `LicenseRegistry` body per
non-SDK lock entry. For each of the 73 hosted packages, one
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

Tracked generated registrants declare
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
identities are not pinned by these declarations.

For unsigned Android CI, `KOTOHA_ANDROID_RUNTIME_REPORT` opts the app into
observing `releaseRuntimeClasspath` after resolution in the Flutter APK build
itself. No second Gradle invocation or independent resolution is used. After
build success the hosted job log lists sorted, unique external
`module group:name:version` and `project :buildTreePath` identifiers (including
`:app`). Missing or malformed inventory fails the step. Only validated rows
are printed; the temporary report is deleted, not packaged or uploaded.

This is a per-run graph observation, not a lock, license review or APK contents
list. Platforms may appear without packaged code; file dependencies, native
assets and build tools need separate evidence. It does not bind artifact bytes,
complete terms, or membership after shrinking and packaging.

Run `49001993202` on source `99735bdc` (publication `05616910...`) observed
49 external modules and three projects (`:app`, `:jni`, `:jni_flutter`) in the
unsigned Android job log (`vcs-read/71590ade5bd6431781fc7884ccbbeda6`): the
AndroidX activity/annotation/arch/core/collection/concurrent/core/customview/
exifinterface/fragment/interpolator/lifecycle/loader/profileinstaller/
savedstate/startup/tracing/versionedparcelable/viewpager/window family at the
versions printed there, `com.getkeepsafe.relinker:relinker:1.4.5`,
`com.google.guava:listenablefuture:1.0`, the four `io.flutter` release modules
at engine `1.0.0-89c39edfdfae2949f6806e4a315c0c08522238b7`, Kotlin stdlib
2.4.0/1.8.20, coroutines 1.7.1, `org.jetbrains:annotations:23.0.0`, and
`org.jspecify:jspecify:1.0.0`. This closes the per-run identity capture only;
license/notice review for these modules remains under the dependency-closure
work. Run `49039707973` on source `e7b24721` (publication `94634731...`, containing
the target-language review-approval invalidation) completed every job
successfully except the expected skipped release-tag validation
(`vcs-read/c67ffc12668649e5b2d8a7c17183b398`), including all four unsigned
artifact jobs. Its schema-7 manifests record the packaged identities the
graph cannot: Android `classes.dex` (581,704 bytes, SHA-256
`897c7103ade61a82bf9e8617963824960c113e476e44b2c00c5f5561caffb112`) inside the
unsigned APK (54,393,344 bytes, SHA-256
`93ac3395a029a4aa83280c8542d8a0aec6333af819e8fc03feb5db109ec0b1c2`,
`vcs-read/4700377f516e41a7bb433345fdac9295`) and Windows `Release/data/app.so`
(6,472,584 bytes, SHA-256
`bc68a97982f4ac271d853301c7c716c59d61adebdf048553728769237aa1a619`) inside the
unsigned zip (12,516,219 bytes, SHA-256
`388cf973ec3b80650f390f4b747a85fcc9155e729d8b1e9192459520de46c07e`,
`vcs-read/c685df27e569447e91c430ac210a760b`). Neither manifest identity proves
DEX/AOT format validity, loading, or runtime execution.

The latest Apple unsigned CI artifacts are schema-8 manifests from run
`52124821142`, attempt 1, on source SHA
`fb0d58fa0ce270c70583bab862f82d224f112214`. The macOS manifest
(`vcs-read/720c8a7292ff472eaf87723b61a18b05`) records a universal
`x86_64 arm64` ZIP of 21,539,432 bytes with SHA-256
`661283ed4840ea827b76895b4a3646f4c31246aee21cec196f8701f8e189dda5`;
manifest, `SHA256SUMS` and disclosure agree (`vcs-read/78a9c749f9c940a99554d1bc746d3849`,
`vcs-read/bfb9e1b7811941de9c7bc6998e4b8b9d`). It records
`unsigned_or_adhoc`, no signing identity, no notarization, and
`not_verified` installability with support and acceptance not established.
The macOS debug/VoiceOver, both architecture-specific export-permission
checks and unsigned artifact job passed on this SHA (`vcs-read/8cb890406f56461c9268f82139eef73e`); signature diagnostics reports success only for the identity-free check (`vcs-read/8814e0aa868b4ed5b95637555138e51e`). The iOS manifest
(`vcs-read/33a39becf9234cc294260f324bbe6bf4`) records an arm64 ZIP of
8,918,152 bytes with SHA-256
`1b93d401b3bb8dc3d1bc1798dc4612212d32c71dfada6022b73aa1c7786010a0`; its
checksum and disclosure agree (`vcs-read/6e8e901e81e84ae0b7201ecc0536f943`,
`vcs-read/b3d474e43cb94e9690ef645937ff218b`), and it has no publisher identity
or provisioning profile. Both artifacts remain CI evidence only; the consumer
macOS release hold is unchanged, with no platform-support, installability or
product-acceptance claim.

License identification for the 49 Android runtime modules above (the
run `49039707973` account, before hosted POM collection existed): Maven hosts
(`dl.google.com`, `repo1.maven.org`, and mirrors) were not fetch-allowlisted
here, so exact-version POM `<licenses>` blocks were not collected in that
account. Instead the
source repositories' license files were fetched (Apache License 2.0 header
verified in each; full-file SHA-256 from fetch receipts):
AndroidX `LICENSE.txt` on `androidx-main` (raw SHA-256
`809fa1ed21450f59827d1e9aec720bbc4b687434fa22283c6cb5dd82a47ab9c0`,
`mizu-fetch/5a81ad59493e64730d3032e3c042af4b117f6f5a2c954001debddc7ffc2c25cd`)
for the 33 `androidx.*` modules; Kotlinx coroutines `LICENSE.txt` at tag
`1.7.1` (`b1febe6399dffb10d19d35e7663ab16300c93cb0476a94115df1cc0097a8ffd8`,
`mizu-fetch/c825d52a6fee54a3d9703bedc256dbd43327bf98d7ff54ec62342b50b28e054f`)
for the four coroutines 1.7.1 modules; ReLinker `LICENSE` at tag `1.4.5`
(`91a9b0c4e997e34a8ff7206807d2da9b69a4fb979d417d6cdde550e0cf52aac4`,
`mizu-fetch/b83144f78192311ac55df41cb19125e6f83d74ce6e5af4e8fff237e48e4f96fb`)
for `relinker:1.4.5`; JSpecify `LICENSE` at tag `v1.0.0`
(`cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`,
`mizu-fetch/e886eb32c3ce17fd2506163669bd2fb33cb5521d372eee98af2d826101cca5d3`)
for `jspecify:1.0.0`; JetBrains annotations `LICENSE.txt` at tag `23.0.0`
(`8c1e966c7855fb54027bcaf6ebe7a43abe4785791e8cf9148c363761d493d097`,
`mizu-fetch/a40135eefdad963636f8ac4e04652911d136eb6ce360f35c658b8fab83e25a64`)
for `annotations:23.0.0`; and Guava `LICENSE` on `master`
(`cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`,
`mizu-fetch/7061ff09dc552774e494dab0de3d81f8c6574724d68a2b45a0e327c3dfabde49`)
for `listenablefuture:1.0`. Exact-version Central metadata indexed by search
identifies Apache-2.0 for `kotlin-stdlib:2.4.0`
(`sources/search-6b99dc9ed6d50ff880ccd6ced4036e577a19b5c2887b6da3fc9282e85463812a`);
the `io.flutter` modules are covered by the Flutter engine pin above. Limits:
AndroidX and Guava license files were fetched at branch tips, not per-module
release tags, and `kotlin-stdlib-jdk7/jdk8:1.8.20` metadata was not separately
fetched. This identifies the license texts; it is not a rights approval and
does not by itself satisfy notice delivery for any future consumer artifact.

### Exact-version POM license collection (unsigned Android job)

The unsigned Android job now also collects exact-version POM `<licenses>`
blocks for the resolved runtime modules. The build step persists the validated
`module group:artifact:version` lines to a modules file instead of only
printing them; the next step converts those lines to coordinates JSON and runs
`tools/android_pom_licenses.py` (Google Maven then Maven Central, bounded
per-file fetch), writing `android-pom-licenses.json` into the same
per-platform evidence directory that the existing artifact upload retains with
the APK provenance. The step is fail-visible. Each row records a status only:
`collected` (exact POM fetched, identity matched, license entries present,
with POM SHA-256), `missing` (HTTP 404 on every root), `ambiguous` (POM
fetched but unusable: no usable `<licenses>` block or identity mismatch), or
`fetch_error`. Rows carry the serving repository and `[{name, url}]` entries
and infer nothing about package membership, notice delivery, rights, or
approval. Every row also records `response_sha256`: the digest of the fetched
response bytes (null when no bytes were received), retained even for unusable
`ambiguous`/`fetch_error` rows so a re-fetch can be compared byte-for-byte;
`sha256` is set only for `collected` rows and is the identity-verified POM
digest. `response_sha256` is byte identity only, not licensing evidence. Until a run records exact rows, the branch-tip license rows above
remain leads, not per-module evidence.

Exact rows were recorded by run `49067026165` at source SHA
`3d316cbeaac44f4e33a6b2d720f4791203a4b278` (publication `97369889...`):
`android-pom-licenses.json` (21,566 bytes, SHA-256
`04ce670af3d12cfbd9bc622029e2029ea44553f1384aac356d0475a38ce1e30f`,
`vcs-read/585ab08ebbc14d3983041a2a7744f412`) contains 49 rows, one per
resolved runtime module: 44 `collected` (exact-version Apache-2.0 POMs,
including the previously lead-only rows: AndroidX modules at
their exact versions, `org.jetbrains.kotlin:kotlin-stdlib:2.4.0` and
`kotlin-stdlib-jdk7`/`jdk8:1.8.20`, `org.jetbrains:annotations:23.0.0`,
`org.jetbrains.kotlinx` coroutines `1.7.1`, `org.jspecify:jspecify:1.0.0`,
and `com.getkeepsafe.relinker:relinker:1.4.5`. Two non-collected classes
remain explicit: `com.google.guava:listenablefuture:1.0` is `ambiguous` (its
POM license entry is empty) and the four `io.flutter` engine artifacts are
`missing` (local Flutter artifacts with no POM at either Maven root; their
terms are the Flutter SDK's, not Maven metadata). The branch-tip rows above
are therefore superseded as per-module evidence by these exact-version rows
for the 44 collected modules. For `listenablefuture:1.0` the ambiguous exact-version POM does not settle
that artifact's terms by itself. Its sole class was identified at the exact
introducing commit `b62d52926b904a8def90fd427acad53d79fa0e9f` (2018-09-11,
the artifact's Central publication date; search receipt
`sources/search-ab52701cbda6a608ccf8c5d9100c78e80a972fef531fe8b53d025a2394c85c96`):
`ListenableFuture.java` carries Copyright (C) 2007 The Guava Authors under
Apache-2.0 (raw SHA-256
`25e03c1f9be77fe9e7d324c80acca5579f3d3c318dfd04dc7cb6b94f7bf91808`,
`mizu-fetch/83e5e3e9b84e8a2e9c5b241572b3e8ff1490318e2c02f290699d23966b1fa0bc`).
This binds that class's terms at its introducing revision; it is not a
per-module POM row, package-membership proof, or rights approval, and the
branch-tip LICENSE text above remains only a lead for the full license
body. Collection is
identification only: membership, rights approval, and notice delivery for a
consumer artifact are separate gates.

Android CI saves the primary Gradle dependency cache only after both emulator
suites pass, so it can include test-only downloads. Failed runs can seed
run/attempt-specific partial entries instead. The unsigned Android build only
restores these caches; a cache hit is not evidence of locked dependencies.

### Desktop file selector plugins

The locked plugins share the same BSD-3-Clause `LICENSE` (raw SHA-256
`420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d`).
Each package's normalized text matches its own required `NOTICES.Z`
fingerprint. Both sets of native sources, including Pigeon 27.3.2 output,
refer to that license and credit The Flutter Authors (2013). Keep the
copyright, conditions and disclaimer in source and accompanying binary
materials; no endorsement without permission. No additional notice was
identified for these plugin sources.

- `file_selector_windows` 0.9.3+6: CMake builds a shared plugin from five
  C++ files and five headers, linking `flutter` and `flutter_wrapper_plugin`.
  GoogleTest belongs to the conditional test target, not this library.
- `file_selector_macos` 0.9.5+2: SwiftPM declares no package dependencies;
  the two Swift sources import Apple frameworks and FlutterMacOS. The target
  processes Resources, including the privacy manifest.

SHA-256 of path-sorted `sha256sum` lines (package-relative paths, all files
under `windows/` except `windows/test/`, or all under `macos/`, respectively):
`8f95e3a26a74a2896a515d3eaf5a635670b14d44201a38faf82d733ea18e20ee` and
`1d3ff6a8188c78c2d2b20477b73b91a5f15af0c02080afbda487c0e8d0daf64f`.
These identify local offline inputs, not the actual compiler inputs, linked
framework terms or derivation of any packaged binary.

### libsodium native sources

`sodium` 4.0.3 (Pub lock SHA-256 `39e680be4e56282ed3545c1d4e2daec0230ee8db6358b3647e1ece89c72728b4`)
contains `3rdparty/libsodium-1.0.21-stable.tar.gz`. The [package notices](model_terms_import.md#verification-library-and-notices)
cover the Dart BSD-3-Clause and native root ISC terms, not the following
additional file terms. SHA-256 of the inspected inputs and bundled text:

| Input | SHA-256 |
| --- | --- |
| Nested tar.gz | `d7554ece208ff9a49b27ec9c82fd2c88058655fb8fbed2eebea6011048a24dfd` |
| `libsodium-stable/LICENSE` | `508a76d186356c0dd807a670ef510964f8724557024796a2c426c6c0e19ab683` |
| 28 notice-bearing library files below (manifest) | `0b4e4adff7ec1b99d2122a4016f5e70b20817a7ca017b49ec8d2938e14477df4` |
| `builds/msvc/resource.rc` | `876ca5db69e530881a75a7ad4cddf826fa88ee045fc1b422c800f2e88a0a2a45` |
| `hook/build.dart`, `lib/src/hooks/{constants.dart,sodium_builder/*.dart}` (10-file manifest) | `56c73ded060f1723ea61c4695f7b3505d457890d605ad35c3874394dfc9ea0f1` |
| CC0 1.0 Universal legal code (Debian `common-licenses/CC0-1.0`, separate from tar) | `a2010f343487d3f7618affe54f789f5487602331c0a8d03f49e9a7c547cf0499` |
| `assets/licenses/libsodium-1.0.21-native.txt` | `74198e02b951fcdc03915bda459b1d1bf29e36e84ab0256f350c34c29cf77aeb` |

Manifest hashes use path-sorted UTF-8 lines: lowercase file SHA-256, two
spaces, path relative to `libsodium-stable/` or the Pub package, LF
(`commands/6752e342bebb4bccabe1c440247eff45`). The supplemental registry
entry shares identical conditions and disclaimers, retaining distinct
copyrights. `test/licenses_test.dart` pins the asset and compares its entire
whitespace-normalized body to the entry, separately from the ISC pin.

**File terms** under `src/libsodium/` (cumulative where included):

- Permissive BSD two-clause: `crypto_hash/sha{256,512}/cp/hash_sha*_cp.c`
  and, under `crypto_pwhash/scryptsalsa208sha256/`, `pbkdf2-sha256.{c,h}`
  (Percival 2005,2007,2009), `crypto_scrypt.h` and the `nosse` implementation
  (Percival 2009, Peslyak 2013), and the `sse` implementation (Percival 2009,
  Peslyak 2012,2013). Retain copyright, conditions and disclaimer in source;
  reproduce them in documentation or other materials accompanying binaries.
  `crypto_scrypt-common.c` and `scrypt_platform.c` instead carry Peslyak’s
  2013 unconditional permissive grant and the same disclaimer.
- `crypto_generichash/blake2b/ref/blake2.h`: select **CC0 1.0** from CC0 OR
  OpenSSL Licence OR Apache 2.0, not the other branches. Neves’s `blake2b-ref.c`
  and `blake2b-load-{sse2,sse41}.h` also identify CC0. In `crypto_pwhash/argon2/`,
  Dinu and Khovratovich’s `argon2.{c,h}`, `argon2-core.{c,h}` and five
  `argon2-fill-block-*.c` variants, plus Pornin’s `argon2-encoding.c`, use
  CC0. Include one copy as requested. This public-domain waiver has an
  unconditional license fallback, not a patent, trademark or third-party grant.
- Bernstein’s `crypto_core/hsalsa20/ref2/core_hsalsa20_ref2.c` and the four
  `crypto_stream` reference files for ChaCha20, Salsa20, Salsa2012 and Salsa208
  state public domain; no separate conditions or explicit fallback are given.
  Preserve those statements, not an inferred CC0 grant.

**Build scope.** Unless skipped or code assets disabled, the hook uses the
nested source and emits a static or bundled dynamic code asset by link-mode
preference. Android, iOS, macOS and Linux builders use configure/make;
`src/libsodium/Makefile.am` includes SHA-2, BLAKE2 and Argon2, with scrypt
under `!MINIMAL` (default; hook does not request minimal). Windows uses
MSBuild `ReleaseLIB` or `ReleaseDLL` with a detected VS project; e.g. the
VS2022 project lists SHA-256, scrypt including SSE and the Windows resource.
These are candidate inputs, not proof of architecture selection, linked
objects, loaded code or delivery of notices in any particular bundle.

**Outside that evidence.** Build machinery (including GPL-family text and
exceptions in tools such as `build-aux/ltmain.sh`), tests and CI files are
not the library asset. Review their own terms before redistributing tools or
the source archive. Do not infer clearance of unverified derivations (e.g.
`codecs.c` credits CodesInChaos), generated or exported files, or platform
runtimes. Resolve outstanding provenance and applicable terms and match each
release’s actual members, linkage and accessible notices before approval;
unknowns remain blocking.

### Packaged notices

All four platform manifest jobs compare supplemental notices in
the final archives byte for byte with all tracked blobs under `assets/licenses/`
at checkout HEAD (Git pins LF). Each must appear once as a regular file with
exact case; extra files in the notice directory are rejected.

- Android copies the release APK unchanged. Flutter merges its assets into
  APK assets: `assets/flutter_assets/assets/licenses/`.
- iOS uses `ditto --keepParent` on the Runner target's app. Flutter embeds
  its assets in `Runner.app/Frameworks/App.framework/flutter_assets/assets/licenses/`.
- macOS likewise preserves the app directory. Flutter writes the files under
  `Kotoha.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/assets/licenses/`.
  The check reads these entries directly, not through the framework's
  `Resources` or `Versions/Current` symlinks.
- Windows also checks before transfer, at `Release/data/flutter_assets/assets/licenses/`.
  Only Windows normalizes ZIP separators.

At each `flutter_assets/` root the same check requires one regular `NOTICES.Z`.
`tools/flutter_notices.json` allows a single gzip stream up to 512 KiB and
4 MiB of decoded UTF-8 bytes (local test bundle: 101,107 and 1,343,074 bytes).
Following Flutter's `ServicesBinding`, sections use an 80-hyphen separator
line and a blank line between package labels and nonempty text. As in
`test/licenses_test.dart`, all non-SDK packages in the generated `pubspec.lock`
are required, including dev dependencies: Flutter collects from the entire
package configuration. The configured SDK label is `flutter`; the local bundle
covers all 80 external packages and this label, not the other SDK package names.

The archive check and registry test both require the hosted keys in
`tools/notice_reviews.json` to match the entire non-SDK lock set. They verify
one source-bound body per hosted package, one `libsodium` ISC body and the ten
`flutter` bodies, independent of order. A shared section counts for each label.
Collapsing whitespace runs to one space and trimming each section matched all
81 pins in the local test build (`commands/95bbce856173482cab6e5b46222ad1e4`);
this checks normalized text, not exact formatting or runtime presentation.

CI manifest schema 7 records supplemental files in `notice_files` on every
platform. Each inventory entry
contains the archive-relative `path`, uncompressed `size_bytes` and `sha256`,
sorted by path (case-insensitive on Windows). Windows-only `windows_code_files`
streams hashes from the final ZIP for `.exe` and `.dll` members and the Flutter
AOT file `Release/data/app.so`, not arbitrary `.so` files. Paths use `/` and
must be unique ignoring case. Both `Release/kotoha.exe` and the AOT file are
required regular files; the AOT file must be nonempty. Its identity does not
establish format, signature or runtime loading.

Android alone includes `android_code_files`, the nonempty regular
`lib/<abi>/*.so` members of the final APK. At least one is required. Android
`architecture` lists their distinct directory labels in sorted order, joined by
commas. Neither the labels nor the hashes verify ELF architecture or derivation.

Android also streams bytecode identities into `android_dex_files` from the APK
root: `classes.dex` is required; secondary names use decimal indices from 2
without leading zeros (`classes2.dex`, `classes10.dex`, etc.). Each must be
unique, regular and nonempty. Nested assets and unrelated `.dex` names are
excluded. This is not DEX validation or proof of which code loads at runtime.

`ios_code_files` and `macos_code_files` inventory regular Mach-O candidates in
their respective final `ditto --sequesterRsrc --keepParent` ZIPs. The required
main paths are `Runner.app/Runner` and `Kotoha.app/Contents/MacOS/Kotoha`.
The scan uses four-byte thin or universal magic (32/64-bit, either byte order),
not suffixes or permissions. It hashes versioned framework files directly,
skipping symlinks and `__MACOSX/` metadata. Duplicate paths (including case
and canonical Unicode collisions) and non-directory ancestors fail the check.
Magic can match unrelated or truncated files; this does not validate Mach-O
structure, slices, signature validity or source derivation. The pre-ZIP Apple
signature checks still apply: iOS is strictly unsigned; macOS may be unsigned
or explicitly identity-free ad hoc under the contract above.

These checks establish packaging, not notice completeness or distribution rights.

### Windows native dependencies

**Windows `jni` 1.1.2 source review.** The Flutter FFI plugin's
`windows/CMakeLists.txt` adds `../src` and exports the `jni` target file in
`jni_bundled_libraries` only if built. `src/CMakeLists.txt` defaults unset
`JAVA_INCLUDE_PATH` and its second include path to the package's `third_party`;
when JNI discovery (JVM component) succeeds, it builds `dartjni.dll` from
`src/dartjni.c`, `src/third_party/global_jni_env.c` and `src/include/dart_api_dl.c`.
The native build links the discovered JNI libraries. The ZIP checkpoint below
shows a DLL with this name, not which headers, import libraries or JDK were
used. JVM loading, applicable runtime terms and redistribution remain unverified.

For these source files the terms apply together (BSD-3-Clause AND Apache-2.0,
both permissive, no exception identified). This is not binary approval.
The supplemental LicenseRegistry entry retains the Dart API (2012, 2013,
2020) and bridge (2022) notices with the package BSD-3-Clause terms. Retain
copyrights, conditions and disclaimer in source and reproduce them in binary
materials; no endorsement without permission. The annotated JNI header and
NDK-header-generated wrappers carry Android Open Source Project 2006 notices.
Supply Apache 2.0, mark changed files, retain applicable source notices and
pass through relevant NOTICE attributions (no separate NOTICE found here).

SHA-256 (raw bytes; Pub API archive digest matches `pubspec.lock`):

| Input or notice | SHA-256 |
| --- | --- |
| `jni` 1.1.2 archive | `2e91e6087291affd10b31b6c872f3e3ac7dc5d93b51b5ba485d930c8f08bde6c` |
| `LICENSE` | `08a004aa8956c3cf3b24f7f69c966247233953e18e6afaa61191ea47b7eb70f6` |
| `third_party/jni.h` | `121885164802bf76fa6c7b10ffbb7791519d3ece7aec3061addcff046510eb2f` |
| `src/third_party/global_jni_env.c` | `95c1837e3d1952867a13040b00ae78a7a0de62416afb493b4b64ea3a0772a8a6` |
| `src/third_party/global_jni_env.h` | `816c2d2c2a9b9390455ee5a1c845c021d3408e23cada36afa99c5ee46fd8efa9` |
| `src/dartjni.c` | `b49645f2997e7626f6ecf5c30df40790667aaafe4df8cd94021fc455c10ab0da` |
| `src/include/dart_api_dl.c` | `23ff1b8b9d84bce314a3bd1010d36f1542bf6b618ab220ee8bea48cc7f8c71e4` |
| Shared `assets/licenses/Apache-2.0.txt` including appendix (JNI, Abseil and LLVM) | `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30` |
| `assets/licenses/jni-1.1.2-native.txt` | `de1aac3c81a7e33ef7800eb3f1497f826410a84e5358bdb800eb581805eb460d` |

**Current CI mechanism.** For branch dispatches and `v*` tag pushes, the
Windows job checks Authenticode status and packages the same Release tree it
probed. Before transfer, the ZIP inventory must match both probes' executable
sizes and SHA-256 values and every `app/` loader provider by relative path,
size and SHA-256. System providers are not required in the ZIP, and a DLL need not
load at the initial breakpoint to appear in the ZIP.

Independently of loader observations, `bind-windows` resolves `sodium` from
`.dart_tool/package_config.json` and checks the nested tar.gz against the
[reviewed SHA-256](#libsodium-native-sources). Flutter's `tool_backend.dart`
sets output to `build`; its native asset target stages bundled DLLs by basename
in `build/native_assets/windows/`. `windows/flutter/CMakeLists.txt` and
`windows/CMakeLists.txt` install that directory's contents at the bundle root.
The producer requires staged `libsodium.dll` to match `Release/libsodium.dll`
in the ZIP by size and SHA-256. This establishes reviewed input presence and
staging-to-ZIP handoff, not derivation from that input, which code loaded,
or redistribution clearance. No package cache path is recorded.

The one-day `windows-unsigned-ci-transfer-<attempt>` artifact is intermediate,
not validated distribution evidence. The usual plan and tag gates still apply. For branch dispatches, eligibility is per target: a platform's unsigned evidence is produced when the shared checks and that platform's own required checks pass, and its manifest records only those validation results — a failed or skipped unrelated platform neither blocks it nor is attested by it. For `v*` tag pushes the full gate applies instead: every required check plus release-tag validation must pass before any target is eligible. An omitted platform in a branch run therefore means only that its own prerequisites did not pass in that attempt; it is not full-matrix evidence and says nothing about the omitted platform's product checks beyond their recorded outcome.
The eligible matrix job downloads only that run's current attempt and checks
the ZIP against the producer digest passed through the plan before writing
the manifest. It neither rebuilds nor extracts or executes the app. A retry
needs a Windows producer in the same attempt; rerun the whole workflow if
necessary. This mechanism does not retroactively bind earlier evidence.

**Same-build checkpoint.** Run `48951253098`, attempt 1, source
`c9aae5eb39495b3d784265835c925ef5d718017b` passed the Windows build and
unsigned artifact checks (jobs `150559949608` and `150571145417`). The
12,491,699-byte ZIP has SHA-256
`e046fa2f027647b9c5bd58efc7438e18b2aec02ad2f7dea7b03189b15b880bb7`
according to its manifest (`vcs-read/c43f093f16e346529dee91cb6dc1f407`).
This run predates the supplemental notice and AOT checks. Its
`windows_code_files` covered only `.exe` and `.dll` members.

| Member under `Release/` | Bytes | Comparison with Release probes |
|---|---:|---|
| `kotoha.exe` | 90,624 | Size and SHA-256 match both probes |
| `file_selector_windows_plugin.dll` | 109,568 | Size and SHA-256 match loader |
| `flutter_windows.dll` | 21,289,472 | Size and SHA-256 match loader |
| `dartjni.dll` | 58,880 | No initial load established |
| `libsodium.dll` | 473,088 | No initial load established |

The import and initial-breakpoint summaries (`vcs-read/dccaa2113c2243ce9f155b3cf545507a`,
`vcs-read/752c5342b3594c7388ae8c12a05d086f`, `vcs-read/f4dd99df7cff4cbf87c0ff6239bb6ff3`)
identify executable SHA-256
`4f83fa60f5b0541499302c63c3daa1a35b812501dc1c7b0c8d5ae5ff2fb9b388`,
17 direct imports, no delay imports, six CRT API contracts and 42 providers.
This comparison establishes neither later loads, availability on other systems
nor redistribution rights.

## CI evidence records

Use receipt-bound status and manifests from the exact CI run. CI evidence and
its unsigned or identity-free ad-hoc checks do not establish release readiness,
artifact acceptance, installability, platform support, distribution rights, or
normal launch. A skipped or missing job establishes no result for that check.
