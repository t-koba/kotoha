# Native-engine feasibility probe

> **ARCHIVED:** This is a historical experiment log, not a current product
> design document. Its inline fetch, VCS, and experiment receipts are internal
> record IDs that outside readers cannot verify. The current product design and
> release gates supersede this log; engine adoption remains disabled.

This is **developer tooling only**, not product inference or distribution
approval.

## Kotoha source-tree integration boundary

The Kotoha tree at published SHA `46cb7a81524d62efb39f51dd3069f7785b815f9e`
(source commit `16250339fada55259d86e1e98303ead24ed9bfdb`, code digest
`1eaaf78b6bc1dcebcbd9ccc0d3e0a7e645d5ff699caa5b53e0317050d1b7ebc6`) was
searched using tracked source and configuration paths. A bounded case-insensitive
search for `llama`, `ggml`, `gguf`, `llama_model` and `llama_cpp` across `lib`,
`android`, `ios`, `macos`, `windows`, `test` and `pubspec.yaml` found three files,
all tests: `android/app/src/androidTest/java/org/kotoha/app/ModelPackageTest.java`
uses a fake `IntegrityPackageProvider` to check package-file lengths and digests;
`test/model_file_integrity_test.dart`
uses `.gguf` paths in metadata-only method-channel tests; and
`test/execution_failure_test.dart` uses `secret.gguf` only as a path-redaction
fixture. These identifiers had no hits in the tracked application runtime or
package configuration paths. A second bounded search of those runtime paths for
inference, engine-load and native-engine API terms found only comments in
`lib/language_roles.dart` and `lib/model_capabilities.dart`, not an engine call
or loader.

The tracked upstream-engine build path is separate developer tooling:
`tools/engine_probe/CMakeLists.txt` fetches the pinned upstream archive and adds
only `examples/simple`; `.github/workflows/engine-probe.yml` labels its target
“Build upstream llama-simple (not linked to Flutter).” The separate
`unicode-replay.yml` workflow checks out upstream generator/table sources for a
normalization replay. Search and source-context records:
`commands/43da967bf9e0400394408dccb96a79bf.json`,
`commands/8a7f47012e5e4fa7b8adf53e1667905a.json`,
`commands/4775d2435d3248fd9d3f82965887819f.json`,
`commands/cc9979c743e74cc9b8b96bfc610a0e7b.json`,
`commands/c24c8a43ab304a37bed7d19d6a36c429.json`,
`commands/be338f320ef04df9b2e980a5c8f07e1a.json`,
`commands/5d68ff8e861943b299d4538a0f42bb11.json` and
`commands/f80d4dc4f0c9414e96f35dcaab279391.json`. This establishes no explicit
Kotoha-owned llama.cpp
integration in the scanned tracked application paths; it does not prove
function retention, deployed binary contents, runtime use or absence of external
build integration. Engine adoption remains disabled.

The recorded cross-platform native-engine probe publication is
`7af8a0d2b7137ed1744cf91ecc2590c8311e30bd8610b3eae392e426956ff9ca` / SHA
`c93832fb23347f50350eb3afd6caa0f796ffa7e0` (source commit
`cfe1a6d17d051a9ae9db317b2c222d7eb5f3dd62`). The Windows x64 CPU feasibility
job `132531217461` passed (status `vcs-read/deae3dd2ab9a489a83f94e9dbab8bff4`,
log `vcs-read/c3861e006741403c8bc6e06fad4951c9`); its bounded SIMD witness is
reported below. The Android API 35 x86_64 job `132531217209` failed on line-table
capture and emulator/adb readiness (status `vcs-read/ca1cb4b6b5634c4b8cba50dff0d481ad`,
log `vcs-read/3921c57ee27246a9b8021465d43246ae`).

A later exact Android API 35 x86_64 parser/capture job passed on publication
`5b9a3e4664b46519d9aca643b82627b597c8142afec4c2483c3f625da7907598` / SHA
`d931a6f329ff035e3337b105abc9577234733456` (job `132568833814`; status
`vcs-read/2a503ed877be40f59d2d1a6ffc5cfbdc`). Its selected-member capture
recorded libunwind 5/5 and compiler-rt 1/1 without DWARF/line tables, and
completed line-table capture for libc++ 26/26 and libc++abi 15/15; the bounded
real-model smoke also passed (`vcs-read/31d15484e7d94556828ecab6187597ef`).
These results establish parser/capture feasibility only, not member source-byte
or patch identity, notice applicability, redistribution rights, translation
quality, adoption, or physical-device behavior. The retained evidence cited
here does not state a Windows outcome for the later snapshot; the Windows result
above is the separately inspected c938 job.

The separately recorded full application-CI run on SHA
`3cfbd484d16045f8d5d73c7364ed1d2152ff66c5` (run `43600548177`; exact-SHA
status `vcs-read/52aa297f227a4362a324165b72686a54`) passed Design, Flutter, Android,
Windows and iOS checks, but its macOS accessibility probe failed before opening
the save panel; no panel, cancellation or draft-preservation assertion ran (log
`vcs-read/0f82e5be2e974f5fb23ae06a206b8828`). This application-CI result is
separate from the later `c93832f` engine-probe publication; see
`design/text_export_audit.md` for the save-panel status. Engine adoption remains
disabled.

Historical CI evidence follows; it does not supersede the exact probe status
above.

An earlier exact full-CI publication
`523041581cee6bae793cc1ec6be19f5debbdad74b74a0078cbb2a99c49d8b823` / SHA
`38abcdd872705ec2471008098954abd6c85900a7` (run `42511182547`; status
`vcs-read/715ab52343a140a88ea34f3b46058920`) passed Flutter, Design, and Windows
checks but failed Android and Apple. Android instrumentation completed 20/20
tests, then `emulator-5554` went offline and the emulator segfaulted; the
profile-enabled EXIT trap's unbounded `adb logcat -d` waited for a device until
the 15-minute step timeout (`vcs-read/da49a97da804433f8cffbfe98da192a8`,
`vcs-read/61ec684a2b6f40d7be81760512a14098`). Commit `f325740` bounds only that
failure-only diagnostic capture. Its exact descendant publication
`cbf0b61c94cf751c9bd5b9ceb762a5a33cd16e8f185f9d75f0c01e5a972181c0` / SHA
`a21fec460dccca6deaa21cf6f39f6f4dcbc31039` passed `CI / Android debug build`
in run `42518891353` (job `128848195312`; status
`vcs-read/241617f0fc3e4580a1790e03c927cb31`). The job finished in 294 seconds
with 20/20 tests. Its exact log shows `adb logcat -d` is guarded by a 10-second
timeout plus a 1-second kill-after. The retrieved log is truncated, so it does
not establish whether logcat completed or reached that bound; the successful
check does show no long teardown hang on this run. The earlier emulator
segfault remains unexplained and is not attributed to this cleanup change.

The same exact publication passed Flutter, Design, and Windows checks, but
`CI / iOS and macOS debug builds` failed in run `42518891353`, job
`128848195290` (status `vcs-read/98dac5be6afa40f28a9042f0f0e3b3d9`). The
failure occurred before the native save-panel UI test: the macOS probe's
`osascript -e 'tell application "VoiceOver" to activate'` ended with
`VoiceOver got an error: AppleEvent timed out. (-1712)` at 20:22:36, before the
subsequent `xcodebuild test` command (log `vcs-read/a29b60558b414990b38eeb8b8c8c180d`).
Because the step uses `set -e`, the native panel test did not run in that job.

The later exact publication
`5c43ff5c00f01c6a1263dce2566d34a3e2de35794f67dd39ebd4d5ec9c9c939e` / SHA
`12287a8818759667fd48151767ac5b5fed79f84d` passed Flutter, Design,
Windows, and Android checks, but its Apple job `128857705944` failed in run
`42522013903` (status `vcs-read/3831345c30c94d85aa39022746f963e7`; exact log
`vcs-read/18d6f59f26554ebaa0948360aa6d6aaa`). The bounded `VoiceOverStarter`
wrapper returned far enough for the native UI test to run, but the test again
failed at `NativeExportPanelUITests.swift:76` after one window-coordinate
scroll. Its sanitized diagnostic finds an 800x632 window but no translation,
source-language, or source-text elements and zero XCUI scroll views. The four
native `RunnerTests` passed; the native panel, cancellation, and draft-
preservation assertions were not reached. This confirms the AppleEvent timeout
was bypassed but does not prove VoiceOver activated the Flutter semantics tree
or establish a product/Flutter defect. The assertions and deadlines remain
unchanged; the next exact CI adds only a process-presence diagnostic after the
VoiceOverStarter invocation.

The exact Android pinned-NDK line-table report `ndk-member-debug.json` from
publication `e4627bd337029fec04f4af39799566a7b0a7469dd68bad57d6a5c624e9469d16`
/ SHA `5752035ff2adb68a51b78c020f1d52ec7d5be1ba` is 307,918 bytes, SHA-256
`139da8091943746a993a95b75b9f7f66d381f6c39163aa2ac184aa12fc02961c`
(`vcs-read/f4f31cc0c31d42f3bbe2919e3dae45e4`). Its recorded archive-manifest
hash `2cafd537db2a905e0cb4a746ae365a38c0f4c74aaf5e4bf45ff3772e140c27fc`
matches the 5,417-byte link-map-bound manifest (`vcs-read/0436c179b0f14cb190c081c49319dd23`),
which names all 26 selected `libc++_static.a` members. The report binds archive
SHA-256 `893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`
and link-map SHA-256 `2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`;
it records 26 compile units, 26 line tables and 1,506 file entries, but zero
MD5 checksums. Its first member record names `libcxx/src/algorithm.cpp` as a
component-relative DWARF path; such paths are source-location clues, not byte
identity, and no candidate-byte comparison is possible. The exact NDK
patch-source manifest at this publication is 1,526 bytes, SHA-256
`d8dc351b4d2a681fa16997a47c02b01f3921970c62146aa3c776b1dd048ef0b1`
(`vcs-read/687ab920fad249dd8f12f949a88040d0`): it names four patch blobs at
`llvm_android` revision `e727bfb014bd436f581a66a450c939a6983a1fc3` and records
hashes, sizes and Git blob IDs, not raw patches. Bounded experiments decoded
Gitiles responses for all four exact-revision blobs and matched their byte
counts and SHA-256 values to the manifest; no decoded patch files were
retained. The observed non-test diff targets are:

| Patch | Bytes; SHA-256 | Non-test changed paths | Experiment |
| --- | --- | --- | --- |
| `move-cxa-demangle-into-libcxxdemangle.patch` | 3,857; `6a8879953b2133491d4bc6be97332d4d031b837e0175227969f4ef7f7d6ef8b9` | `libcxxabi/CMakeLists.txt`, `libcxxabi/src/CMakeLists.txt` | `experiments/e5793796d8e440c398cb2a3e6210cef4` |
| `9a2fd97d391caf1060e303f636d7113501788d2f-r530567.patch` | 174,905; `9b0a015f44a91d6ed83eb9ba4b0303f0e634daa8874199eb76d74f7d61dba7b3` | `llvm/lib/Transforms/Instrumentation/HWAddressSanitizer.cpp` | `experiments/862ec89446ba4171acffa45aad11455b` |
| `b433076fcbacba8a3b91446390bbea5843322bcd-v2.patch` | 18,250; `2f6b8beec77bfb2bff02b6cf341ff31ec424834aa28c23f30ce18bb12945d8eb` | `clang/lib/CodeGen/CGDecl.cpp` | `experiments/97f297c42c93471bacd504eed6af32bf` |
| `e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562.patch` | 15,251; `4ff1cd2a122ecafc3d8920386bc3387b22c9b01e541931f9096b0f3d1047849d` | `libcxx/include/regex` | `experiments/e34b5a63a6c9455ebd58426e5909a5fe` |

The exact selected-input artifact page for SHA `c9dd460d9392485594a5fa6b0a8b92ae6d66da08`
records `sysroot/usr/include/c++/v1/regex` with SHA-256
`2ea7d95853a15ef16925668750ccdface9deead18c79fb3e8064447ff326d982`
(`vcs-read/92c4b4eeddd64179a6da1b12793ce79f`); its selected archive manifest
also names `regex.cpp.o`. The newer line-table report's exact member record gives
`regex.cpp.o` SHA-256
`c1f4771dcb758744d3a5add17084102095354b0efb685d98f4eb006c1c7b5c67`, size
127,056 bytes, compile-unit path `libcxx/src/regex.cpp`, and a line-table entry
named `regex` with `relative-name` state and no MD5 (`vcs-read/a04ccc41ffbd4a9bbca03a5c43f70ff2`,
`vcs-read/afa363a4859748e9b6fcef46830fe5b2`,
`vcs-read/dcfcff547ed0405d8094872bf02382a9`). These records strengthen the
member/source-path and header-basename overlap only: they do not map that
relative line-table name to the full compiler-read header path or compare the
header bytes to the object. Those DWARF/path and source-hash comparisons did
not establish a patch postimage. The later byte-backed section application below establishes
that the exact pinned regex patch applied to the compiler-reported source
candidate produces this installed header byte-for-byte. That resolves header-
postimage identity, not whether the runtime builder consumed it for any captured
archive object.

The archive manifest names `cxa_demangle.cpp.o` and `regex.cpp.o`; the
source-info/compiler-read comparison below also identifies the regex header as
a selected input. The candidate source named by that compile-unit path,
`libcxx/src/regex.cpp`, was fetched at both the NDK source-info base revision
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` and compiler-reported candidate
revision `97a699bf4812a18fb657c2779f5296a4ab2694d2`; both complete files are
10,538 bytes with identical SHA-256
`87ce61e6756d2a07a5794ed44df844a4c3e02c5cf91cfcf0d3c6626f7e846643` and carry
`SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception` (`mizu_fetch/095318a3e8c5b93590dad1184efd652bebe562ebfb4c8d226aa1666deca3b5e5`,
`mizu_fetch/fc7aa1f8bd4d37a337f3e46da18fcf547b5b2260627315788f9f78ee791ed3b5`,
`experiments/17476b633f934cccb8d1647a09e8091f`,
`experiments/ebe834bf61094809a9a65c962eb82ae1`). This classifies only the
candidate source file; the archive member's DWARF has no MD5 and no
object-to-source build attestation exists, so it does not establish that the
selected `regex.cpp.o` was built from those bytes or classify the other selected
members. For archive-manifest member `cxa_demangle.cpp.o`, the
same-basename candidate `libcxxabi/src/cxa_demangle.cpp` was fetched at both
LLVM revisions `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` and
`97a699bf4812a18fb657c2779f5296a4ab2694d2`; each complete file is 11,815 bytes
with SHA-256 `75d8f3ff6fb628bc57508f4c95cc8534e228c085e4e5167c593ea1cf4f703e97`
and content-derived Git blob ID `bece33a007fcd3deeb47b59915fc4a50129f3b6a`;
both carry `SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception`
(`mizu_fetch/9c9de4853ee7d3598c6119ff4aecc38a3450d06dc54928b5e5ee5c64aa81f42f`,
`mizu_fetch/8564ae4b6236d96f5fb7ba1af0cc1958835ef7f6318fbde1f1863e9aebb8a568`,
`experiments/297e8189f1134f6f87121fb4f94bc3e9`,
`experiments/8d02f9b7971e4a4f9dc0f33e14898fed`). This narrows the revision
difference for this candidate file and confirms its source-level SPDX header,
but the archive report has no member source checksum or object-to-source build
attestation; source-to-member identity remains unproven. The first member
record in the same line-table report names `libcxx/src/algorithm.cpp` as a component-relative path
(`vcs-read/f4f31cc0c31d42f3bbe2919e3dae45e4`). The candidate file at both LLVM
revisions is 2,648 bytes with identical SHA-256
`5965a2ccb91e21d3dbeaa659299e43566a8128d9648743395d1dd14d592ec8a7` and carries
`SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception`
(`mizu_fetch/a56dc473fc2c678671ec9cad7e2f56f5503390d86c98473b3dce53f821fc21b9`,
`mizu_fetch/2445511eff5e44ac61a7a487c93321f0237b4808b26574a700da43e6d7550e98`,
`experiments/aafad769ddee4676be442b6b73ed77f4`,
`experiments/0924469b66474471a6f4bd0b54acb437`). This also identifies only a
candidate source file; the report contains no per-member source checksum or
object-to-source build attestation. These are candidate overlaps only. The
exact regex-header postimage is established below, and the source-info record
plus pinned source-manager logic reports successful application during
toolchain source preparation; neither binds captured archive objects to those
bytes. The CMake patch's configured effect and per-object impact of the other
Clang/LLVM patches remain unproven. The other two patches alter compiler code
that may affect generated objects despite not targeting an engine runtime
member. Path comparisons do not establish member bytes, surviving code, notice
applicability or redistribution authorization. The exact NDK terms
manifest is 2,735 bytes, SHA-256
`6a92040adc41f19068e0e621c0e0b17ff00f6d55d77423312cb7edc61740bff8`
(`vcs-read/9b520d01d9504a7c8779de4ff303ee66`); it identifies broad r28c
package/toolchain/host notices, not their applicability to selected archive
members. The same installed-package manifest records
`toolchains/llvm/prebuilt/linux-x86_64/clang_source_info.md` at 11,370 bytes,
SHA-256 `8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`
(manifest `vcs-read/9b520d01d9504a7c8779de4ff303ee66`; source-info pages
`vcs-read/61750e27275b4599b03cd64cfeedc49b`,
`vcs-read/7d07b5818ac4447ab9d1b1be8281926c`). It declares LLVM base revision
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` and lists patch URLs at
`llvm_android` revision `e727bfb014bd436f581a66a450c939a6983a1fc3`, including
the regex and demangler patches. The separate retained patch manifest covers
four selected blobs only. The exact 11,370-byte `clang_source_info.md` fetched
from the official r28c prebuilt tag (`clang-r530567e/clang_source_info.md`)
hashes to `8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`,
matching the NDK package manifest, and includes the regex patch URL
(`mizu_fetch/fc36f115b303b3ea642e6daae8b8e6ef2d06853baef60668bc15ab0a8c3b7141`;
`experiments/ae3cf212f603467091da4908ceaa89ce`). The pinned
`source_manager.py` at
`e727bfb014bd436f581a66a450c939a6983a1fc3` (11,594 bytes; SHA-256
`8576c5fe3c0a4d596a42bf57a22f75fd151f9ddc465fa605cadf77a0021eef94`;
`experiments/433d21f6f5934121ae38b5165ab29209`,
`experiments/0e8290eac40e4edf9609d8e6611339b6`) applies the patch specification
to `paths.LLVM_PATH` in its non-skip path. Its parser records only patch names
from the patch-manager `The following patches applied successfully:` block,
which its writer emits to
`clang_source_info.md`. The exact packaged file lists the regex patch but, like
that writer, records no source/postimage digest. In the same revision, normal
`do_build.py` runs `setup_sources` before `build_runtimes`; the latter builds
`BuiltinsBuilder`, `LibUnwindBuilder`, `DeviceLibcxxBuilder`, and
`CompilerRTBuilder` among other runtimes. The libc++/libc++abi and
libunwind builders use `paths.LLVM_PATH / 'runtimes'` as their CMake source
root; `BuiltinsBuilder` uses `compiler-rt/lib/builtins`. `DeviceLibcxxBuilder`
sets `LLVM_ENABLE_RUNTIMES='libcxx;libcxxabi'` and copies the NDK
`libc++_static.a` and `libc++abi.a` to `android_libc++/ndk/<arch>/lib`.
`LibUnwindBuilder` selects the `libunwind` runtime and copies its archive to the
Clang resource directory and `runtimes_ndk_cxx/<arch>`; `BuiltinsBuilder`
installs its Android-suffixed archive to the resource directory and
`runtimes_ndk_cxx`. These intended copy destinations match the selected package
paths (`mizu_fetch/72c27f89522d2f7844f7d834fadffe353081ea6a9e7a6d3f0feab3d7e2ea27ab`,
`mizu_fetch/7cc2bb4b42ac11918c627199cdad98bd1cb7accfd15a4f06281caee18cde9898`,
`mizu_fetch/72c3328f77bc75e87f5a3891d87c66413b4bf26ca5d9c30c5fcaaa8e08f0a75a`;
extracted recipe evidence `experiments/d4248f5366ab40d7a9622d29e34c8a6c`,
`experiments/131ef5811f67468483383877d1fc8db5`,
`experiments/9f9b6c81ec0145f587d943c9690307bf`,
`experiments/fed614085be44cce83974d`,
`experiments/b5f618faa1014bacae3acbbb8f4cc64c`; source-preparation/CMake
checks `experiments/0644080a5f02426a8c9f4eba530c2a86`,
`experiments/0bcd37c5d8ce46ccae9b9fd604f8d53b`,
`experiments/56aeb84a7b2b4b9cb3ead40c7c35747d`). This is recipe-level path
evidence only: no matching invocation, build log, output digest, or selected
member/source/postimage comparison ties one execution to these archive bytes.
It also does not reconcile `BUILD_INFO`'s compiler-reported LLVM revision
`97a699bf4812a18fb657c2779f5296a4ab2694d2` with
`clang_source_info.md`'s base revision
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`; identical candidate hashes for some
files do not resolve the provenance of all 47 members.

The pinned `do_build.py::install_license_files()` helper collects `LICENSE.*`
from `llvm`, `compiler-rt`, `libcxx`, `libcxxabi`, `openmp`, `clang`,
`clang-tools-extra`, and `lld`, but omits `libunwind`
(`experiments/c15c23a488514701b0d976d1097f2628`). This project list does not
explain why the candidate's license blocks appear in the package `NOTICE`; they
may be shared with other included projects. With no matching packaging
execution or selected-member/source binding, neither the helper nor the repeated
license text establishes which terms apply to the selected `libunwind.a`.

Official r28c `docs/Toolchains.md` (3,574 bytes; SHA-256
`b8f7fc03a6bd407c657e9e304ce29a14d04803fc67f660d565402a8d892388a2`;
`experiments/00efe36766d243f29d7083f4e4c47dc9`) confirms the LLVM toolchain is
built separately and repackaged by the NDK build, which may remove non-NDK
runtime libraries. Closing the member gap requires a build-provenance manifest
bound to exact archive/member hashes and recording the actual runtime invocation
plus source/dependency digests; the inspected `libc++` and `cxa_demangle.cpp.o`
line tables above have no MD5 checksums. The official prebuilt tree contains the
source-info file alongside `android_libc++` and `runtimes_ndk_cxx` outputs
(`mizu_fetch/f293b9eb178ac56e91af7a0bce95089b8a34097670d28944025d2a6499b79f3b`).
The exact
`patches/PATCHES.json` at `llvm_android` revision
`e727bfb014bd436f581a66a450c939a6983a1fc3` is 55,313 decoded bytes, SHA-256
`0857edf7f3a0f2abfb41ba2540922e47ffc83c797533a86252557333f8c9dc54`
(`mizu_fetch/732dd555acb9ba822eb87db67d6e299f16cad68baee877367c2eb55875141834`,
`experiments/1b45d0b317064fb69ddf5f5a648dddcb`). The exact CI patch manifest
(`vcs-read/83b4bf73434c4982b3bf33a9e7957e85`, full-file SHA-256
`668d72a777049ab68ad67a244ac16cbc44e7797c57c6929bd980a909d4ea8835`) binds
all 51 source-info paths to 11,370 bytes of `clang_source_info.md` with SHA-256
`8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`. A bounded
join of those paths
matched one unique `rel_patch_path` record per path among 137 records and 137
unique paths; all 51 records list `platforms: ["android"]`. The recorded
`version_range.from` and `until` values are retained path-by-path in the
experiment. Two source-info paths omit `cherry/` but resolve to `PATCHES.json`
metadata paths under `cherry/`, consistent with their resolved paths in the
pinned Git tree. `PATCHES.json` has no patch digest or postimage field; its
platform/version records alone do not prove application to this NDK build,
source postimages, notice applicability or legal clearance. The exact package
metadata captured with this probe identifies NDK revision `28.2.13676358`
(`r28c`) and the Linux x86_64/API 35 target (`vcs-read/dd79edc5d7074b7bbf91fa824e640054`,
`vcs-read/538e4b0f84104f01a4a9b1646ca23679`). Its terms manifest explicitly
does not provide complete selected-member mapping; the separate prebuilt-tag
record below adds helper and archive identity evidence.

The exact r28c prebuilt tag provides a stronger, but still incomplete,
provenance chain. Its `clang-r530567e` directory at tag `refs/tags/ndk-r28c`
(`mizu_fetch/3f3c2acddf79ddcbd186c054813c63b0a8a3e60668825f379ff9879037e2fc4d`)
contains `BUILD_INFO` blob `e5ff2a7c1b02f5d5105345a1b4d1c59e2e182a1c` and
`clang_source_info.md` blob `522e44cbb1dd8b24c7daf4db9c408d2f9479cb3c`;
content-derived Git blob IDs match both tree entries (`experiments/7ced0fd618af4ae8a24f050db13c6443`,
`experiments/4a72c42f04e6429ba78fdb62f77382ac`). The 23,825-byte `BUILD_INFO`
(SHA-256 `d4985ee45da1e3188abe64289ba4c54cf45097800a5baff151657553a929b659`, fetch
`mizu_fetch/ea2fff0e1fff296b9481e084a4cf7c201b75855b10abbf895f1f5f1564f2ec80`,
experiment `experiments/7ced0fd618af4ae8a24f050db13c6443`) records build ID
`13624864` and manifest revisions `toolchain/llvm-project`
`97a699bf4812a18fb657c2779f5296a4ab2694d2`, `toolchain/llvm_android`
`e727bfb014bd436f581a66a450c939a6983a1fc3`, and
`platform/external/toolchain-utils`
`dd1ee45a84cb07337f9d5d0a6769d9b865c6e620`.
The package's exact 11,370-byte source-info hash matches that tag file. The
same tag's `manifest_13624864.xml` is a 4,813-byte blob (SHA-256
`f6d04b56172c8d31f11cf7286208caa1dda259d544d72706ca56fc173ac1d47c`, Git blob
`6b6b48efc62d20075361e882885bed5bf89d3e36`) whose content-derived ID matches
the tree entry (manifest fetch `mizu_fetch/268d02f10136113a765a855f0b55762ab58750fde70b733eaa586bbaf716e79e`,
root listing `mizu_fetch/038654a7fb258b489fed61a11c95c5875063bc304dcbe5a1c350c59858e57013`,
experiment `experiments/f8a6987d6f16428b89a1f8079fb39767`). Its 29 project
entries pin the same LLVM, `llvm_android`, and `toolchain-utils` revisions. Its
35-element XML contains only repository-manifest structure: no free text and
no patch/result/postimage element or attribute names
(`experiments/5cefd72e503046578693209b367a8dc2`). The exact `BUILD_INFO`
records an empty `build_configs` object; a bounded scan found no invocation-flag,
patch-outcome, or source-postimage fields (`mizu_fetch/f0762f1e2568ca49a961d8f159b5662d11b2ce5f4d5d6086cb823f6cf2849cf8`,
`experiments/c99878cf25f7421c97f63ae05da03d48`). The tag's `BUILD.bazel`
(665 bytes; SHA-256 `36c08ca73629fa632db40449a4ed18c41693962ba9f2370a592c40004dbab3d4`,
Git blob `06e7548ab01e44ec54c71cd66833bf7ee4ce66f4`) has the matching tree
object and declares package, filegroups, and a Python runtime; a bounded scan
found no patch-application, invocation, or postimage markers
(`mizu_fetch/086ed5cc3fb5d900de31e3c71906e465e43f990ffcd0a2ab70650c703bffd7d9`,
`experiments/abff00ca2ca444daa5253b850c22a8fa`). These exact metadata files
pin revisions and a build ID, not the build's patch flags or postimages; this
finding is limited to the retained tag metadata, not a claim that no separate
builder record exists. The probe's four NDK archive `git_blob_sha1` values
also match their Gitiles blob
IDs under this tag: compiler-rt `b681ebb13e6c285dc6516496817c68bed2e410ba`,
libunwind `8150ca0f28c986030276ba92bf1808c4691f73a9`, libc++
`b5416bc9c2e386d7f0c4561d8cca99d397cda14f`, and libc++abi
`dab6da029cdfac8c822954bd4be98e3dfcbcb896` (archive manifest
`vcs-read/7242484165fb4981bfb2649a160b46c0`; Gitiles listings
`mizu_fetch/9ea11282144297ff23056869e2dfb29120e8b5c5939f933a23a479d8716294bf`,
`mizu_fetch/5f86d547db46faf1b2094837517b8c379fdc88fc511c006708abcc2ed996596f`,
`mizu_fetch/320571fef4ed5cff93699a19ffd7d712a0b48d503e3faf75283b907b59acb47f`; comparisons
`experiments/6c9e107f1d91414cb9a2d02461c7aeb5`,
`experiments/1099fbfefba24d01af1db679b14b3db1`,
`experiments/8e1a71f00da94cdea587c37a57671a30`). This binds these packaged
archive bytes to the prebuilt tag, not to source postimages or patch hunks in
individual objects.

At the pinned helper revision, `patch_manager.py` is 11,196 bytes (SHA-256
`20d0edec2f2fb4f5bb879d17a8f9e3edef96b266669ddc2ed87d8146c9b25160`,
`mizu_fetch/3ae001549f75ab6ea546a6c578d0d4f872c7970928efbf186a5d75df527c4143`,
`experiments/e25a998d7198421eb74c167a3c7c71b7`) and `patch_utils.py` is 22,168
bytes (SHA-256 `28de6c3d1490c269e3ed44910f7df3db3692bdb91ed30499d65c4e5dbbe53e68`,
`mizu_fetch/4d43697c56a780847cf67a1fed63980444ec17ed67c2e80c6550109b7467bf89`,
`experiments/56f3c25876954789bcb7a6be1ef294db`). Normal application uses the
half-open predicate `from <= svn_version < until`; a missing `from` defaults
to zero and a missing `until` to `sys.maxsize`. `apply_all_from_json` walks
`PATCHES.json` order and stops on a patch failure by default; continuation is
an explicit option. The separate `patch_applies_after` predicate is not the normal apply test.
At `svn_version` `530567`, 51 of 137 entries are eligible and all 51 declare Android; their
canonical path-set hash
`866031dd8bc518271b20e2b8f92e027d2342d5b81f81eb9fb8d1e8fd499d4dbf` matches
the 51 patch URLs in tagged `clang_source_info.md` after normalizing its two
missing `cherry/` prefixes (`experiments/8d1088e6ae3d42fc90873f1da44cabeb`,
`experiments/4a72c42f04e6429ba78fdb62f77382ac`). This shows the source-info
list is consistent with the helper's version-eligible set; it is not a record
of patch postimages.

`android_version.py` at `llvm_android` revision `e727bfb014bd436f581a66a450c939a6983a1fc3`
(1,913 bytes; SHA-256 `3749776e83b75d6825ba0b9dca669c4beed7d9e45d2dc45a770f1fce0afa5851`,
`experiments/bf9732a7deff4742a5d9edb6315ee287`) sets `r530567e`, base Git SHA
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`, and numeric version `530567`.
`source_manager.py` (11,594 bytes; SHA-256
`8576c5fe3c0a4d596a42bf57a22f75fd151f9ddc465fa605cadf77a0021eef94`,
`experiments/fabd6eccaf4540fda07751193edadc4f`) passes that number and
`PATCHES.json` to the pinned external helper, parses applied/failed/inapplicable
sections, but writes only the base SHA and sorted applied paths to
`clang_source_info.md`. Its setup defaults are not to skip patch application
and to fail on patch errors; `do_build.py` (46,107 bytes; SHA-256
`7fb259fd207877fa2e8eda90ad62198bfa20ab642241c6e97bdac2f7bee08fb8`,
`experiments/f8f33bab4776497e9616a66b9793dd47`) has a patch-skip option and
conditionally calls source setup. `BUILD_INFO` does not record those invocation
flags or a per-patch helper outcome. Also, its LLVM-project revision
`97a699bf4812a18fb657c2779f5296a4ab2694d2` differs from the source-info base
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`; their relationship is unresolved.
The tag and content matches therefore improve build/artifact provenance but do
not prove which source postimages were compiled, how selected objects map to
those sources, which linked sections survive, or which notices/rights apply.

Android's NDK C++ support guide says libc++ may be linked statically or as a
shared library, and that `libc++_shared.so` is not a system library and must be
included in an app when used. Its generic page summary names Apache-2.0 with
LLVM Exceptions (`sources/search-4898ca8a08820333cdc3d2eb018270f119c86111856f78360c8a7857809186f0`);
a bounded extraction of the fetched page's raw bytes confirms the exact
passage (`experiments/138eb1e07efc4ae4b38ae86a6af72827`, 290,174 bytes,
SHA-256 `3c03f5a8353e9fd6694cd88eaf7d797f046cb07ce41baba06102671a168849a1`).
The candidate `libcxx/LICENSE.TXT` at NDK source-info base
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` (fetch
`mizu_fetch/42de15639a21943905ea4aaf8ea200f41277c3e5a0d56c88b1d9308a44291245`)
and at compiler-reported candidate
`97a699bf4812a18fb657c2779f5296a4ab2694d2` (fetch
`mizu_fetch/65f8796f7902f4add555b0d0bf29e211f731460967bddd171ff6419dac24d6ec`)
share SHA-256
`539dd7aed86e8a4f12cbdd0e6c50c189c7d74847e4fecc64ce2c6ee3a01da38b`. The
fetched file contains both the Apache/LLVM-exception text and an explicit
legacy dual-license block for University of Illinois/NCSA and MIT
(`experiments/4d8660f0fc5249e792fd110f7ce1a358`). This candidate-file
agreement does not bind selected archive members to either source revision.
The generic page summary and component/relicensing evidence below therefore
do not justify an Apache-only classification; NCSA/MIT alternatives and
incomplete relicensing remain in scope.

The exact Android API 35 x86_64 probe publication
`ab0e4c71f09a95cee50e9d8b5f654f8df46071185c9eb3ad60394010e6a16d50` / SHA
`a7d9ff104e50454b9e018544d92d429ea3d13b06` has a map-bound archive manifest
listing `libc++_static.a` (14,336,094 bytes, SHA-256
`893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`) and
`libc++abi.a` (2,792,306 bytes, SHA-256
`11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c`); its
ELF `DT_NEEDED` list is only `libm.so`, `libdl.so`, and `libc.so`, with no
`libc++_shared.so` (`vcs-read/73b9d6e07992495fbfb5ad63545171fd`,
`vcs-read/37f19f698a084721890f376e92a59fe0`). This proves static NDK C++
archives in the developer probe only, not a product APK/AAB's linkage. The
static archive's selected-source and notice mapping remains unresolved; any
product runtime choice requires its own exact build and package evidence.

#### Targeted diff-path triage of additional NDK source-info patches

The exact installed NDK source-info record (11,370 bytes; SHA-256
`8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`,
`vcs-read/e7514a280e224efba480dcacee62643b` and
`vcs-read/33c69ea3726f4d5d96b1900a267482ff`) names a broader set of patch URLs
at `llvm_android` revision `e727bfb014bd436f581a66a450c939a6983a1fc3` than
the four-patch hash manifest. To narrow likely component overlaps, ten
additional exact-revision patch blobs were fetched as Gitiles base64 text and
decoded only in disposable experiments. The experiments retain only each
patch digest, byte count and diff-path metadata; they did not write or retain
decoded patch files.

| Listed patch | Decoded bytes; SHA-256 | Changed paths from diff headers | Relation to the selected x86_64 archive set |
| --- | --- | --- | --- |
| `ee870e593a82a6478ff1d8b3f1bd8a45aa1bf650.patch` | 1,627; `8fc2cbaffc98a81892bb881f4d85b915b7028ecd2e858fb04f7ee72ee167137b` | `compiler-rt/lib/hwasan/hwasan.h` | Hwasan runtime header; the selected compiler-rt archive candidate is `lib/builtins/emutls.c`, not a Hwasan member. This does not show whether the patch affects a configured compiler pass or was applied. (`mizu_fetch/d7f9d780f241cfc5cf78e482cd0fc020a30438bb402f5161b30f3145865e8057`; `experiments/c7eccfb0636f40ccb64859fdb7839850`.) |
| `933d6be8e8c4a81f6409f4daaf704e7f363c6508.patch` | 12,960; `67b6df44c2b7c3d766815c1af4615c1ab03622da850d37cc61440d5195111156` | `compiler-rt/lib/builtins/cpu_model/aarch64/fmv/android.inc`; `compiler-rt/lib/builtins/cpu_model/aarch64/fmv/freebsd.inc`; `compiler-rt/lib/builtins/cpu_model/aarch64/fmv/fuchsia.inc`; `compiler-rt/lib/builtins/cpu_model/aarch64/fmv/mrs.inc`; `compiler-rt/lib/builtins/cpu_model/aarch64/fmv/sysauxv.inc`; `compiler-rt/lib/builtins/cpu_model/aarch64/hwcap.inc` | All changed paths are AArch64-specific, while this probe selects `x86_64` runtime archives. This is no direct path overlap with the selected ABI; it does not identify the installed toolchain's complete transformations. (`mizu_fetch/8869b0c089ec568c40e861834cd807da055a54ef081a869813c8b0c458efff87`; `experiments/a8329f82e9b84d6294e5906526e167f4`.) |
| `f886dfed3ae6cf70827cedc8d8aefde6250a239b.patch` | 4,733; `1e7a30444f33594f27ec14faf8d51b21a702fb1f452f16dc886779ed62e7a7f9` | `libcxx/include/__config` | A libc++ header candidate relevant to selected libc++ sources; the existing member DWARF and selected-input artifacts do not establish that this header was an input when the NDK archive members were built or that the patch postimage is installed. (`mizu_fetch/bd3a51e1edf0215b57525eb32113bec5f9f5e6e98d720651797a8d574cfe57fa`; `experiments/0fd7df35fea843e6aee10ed03d3d3b49`.) |
| `79a32609759af317a62184c2c7b1300263a336c8.patch` | 2,630; `b89bfe4221e5bbe7a7e2a960be024ef3463dae5aebf1fee9af51a92768f3ec3c` | `llvm/lib/Transforms/Instrumentation/HWAddressSanitizer.cpp`; `llvm/test/Instrumentation/HWAddressSanitizer/mem-attr.ll` | Compiler-pass implementation plus its test, not a selected archive source. It may affect generated code only when the relevant pass is active; this path summary proves neither activation nor application. (`mizu_fetch/66a1111145b32e0c433ccd6e9f95fb4d001598c7f3972705243d6d486a7c1b59`; `experiments/8fd90d122b4242ffb2eafd490a29d889`.) |
| `2620ccc3cdebcaa53b96b5f4d79ffe3951534e07.patch` | 4,808; `8b653e64f6d9941acd5f0cd9e3bf8930366cee363d1946a9edf511645da004be` | `clang/lib/Driver/ToolChains/Linux.cpp`; `clang/test/Driver/android-link.cpp` | Potential Android link-driver behavior candidate. The exact probe ELF reports each `LOAD` segment with alignment `0x4000` (`vcs-read/a66e93ede89f42c7aa5978c1a86ec424`), but its selected-link-input artifact is not the driver invocation and does not attribute that output to this patch. (`mizu_fetch/9c4515888efc13e976518a564ccf139f6b97ccd18bc4993a11a0d2bd52549365`; `experiments/51530c3c86544520ad669a1da0dcef41`.) |
| `b20360abeb3a80281dc082f1e093abd13cb1ee4c.patch` | 2,441; `24ac485245fcac93b3ce419ba77829aa91d6958f28229983bb47a8e59fe5ca0b` | `clang/lib/Driver/ToolChains/Arch/RISCV.cpp`; `clang/test/Driver/riscv-features.c` | RISC-V driver path and test; no direct x86_64 selected-ABI path overlap. (`mizu_fetch/ced0872c84260a6b0a57b43694880055200254dbdd481153e59d7847086785d4`; `experiments/f426820e9c75442bb44301d0f521d4e5`.) |
| `e1c36bde0551977d4b2efae032af6dfc4b2b3936.patch` | 6,138; `826583402da8b0b178b4936754d5d248edd196235181ec300b012efe0d00bf23` | `clang/lib/CodeGen/CodeGenModule.cpp`; `llvm/lib/Transforms/Utils/ModuleUtils.cpp`; `clang/test/CodeGen/kcfi-normalize.c`; `llvm/test/Transforms/GCOVProfiling/kcfi-normalize.ll`; `llvm/test/Transforms/GCOVProfiling/kcfi.ll` | Clang/LLVM code-generation and transform paths, not runtime-source members. The patch could affect emitted objects if its code paths are exercised; exact application and effect on the selected objects remain unproven. (`mizu_fetch/b2fc7f587fbe2eaaf94a56bb7bcd0bffbab5efc87e6cd751ca413c2c7d741f5c`; `experiments/de0e3054c560456684ab4156af3e0454`.) |
| `Add-cmake-c-cxx-asm-linker-flags.patch` | 1,689; `82db3a79b15b628560e212a5097183333e2efab41a94a2dae70d7ccd81e8084a` | `bolt/CMakeLists.txt` | BOLT build configuration only; no direct path overlap with the selected runtime archives. This does not establish whether BOLT was configured or the patch applied. (`mizu_fetch/89cae347fb3b4d2d70204c35453550b9ae3baf8e12288696a5a401d24e003934`; `experiments/57fc6f420fc74d5d96888ea676cb0931`.) |
| `Add-stubs-and-headers-for-nl_types-APIs.patch` | 6,261; `bba2c01db66c2e29d29b600c342a258b6bb0cb5a0428d22870385bb1065263fe` | `openmp/runtime/src/CMakeLists.txt`; `openmp/runtime/src/android/nl_types.h`; `openmp/runtime/src/android/nltypes_stubs.cpp` | OpenMP runtime paths, not selected runtime archive members or the captured CPU engine source set. No direct path overlap is shown; this does not establish patch application or build configuration. (`mizu_fetch/6d89a8fab6cd837532af9381c9a29b406e543c9cb2c6f3240063a3743e79ef87`; `experiments/3e6f3498104740e88cd8408532c7b8b1`.) |
| `402eca265f7162e26b8b74d18297fd76c9f100de.patch` | 5,118; `969a0282b3063728849280c7f17510e30c4859016dd7cbbced53660afe30398a` | `clang/lib/Driver/ToolChains/CommonArgs.cpp`; `clang/test/Driver/frame-pointer.c` | Compiler-driver behavior may affect generated objects if applied and enabled; it is not a runtime-source modification, and this metadata does not establish effective flags or impact on the selected objects. (`mizu_fetch/250380164621c9dea0027eeecc4fc7c044aa863bfc137d848a5e99f17416b89a`; `experiments/d37a11989fdd42a2ab4f75746ade2af2`.) |

Together with the earlier exact-revision diff-path triage, the source-info list
contains candidates that target libc++ (`include/regex`, `include/__config`),
libc++abi build rules, compiler-rt/HWASan code, and Clang/LLVM code generation.
The exact archive manifest and member-name/source-list comparisons still do not
bind any installed or selected member to these patch postimages. The probed ELF's
16 KiB `LOAD` alignment is an output observation only; the artifact does not
record the NDK driver's actual link invocation or show which configuration
produced that alignment. The exact 11,370-byte installed source-info file
(SHA-256 `8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`)
lists 51 unique patch URLs, all at overlay revision
`e727bfb014bd436f581a66a450c939a6983a1fc3`; a receipt-bound official fetch and
strict bounded decode independently matched this count and digest
(`mizu_fetch/79fcbaa5df77505c3532256826474bd6e255477ef2c7e62069f8e10c7c493087`,
`experiments/b9710492822e47d3a64e06bdc70225c6`). Existing retained evidence
hashes four patch blobs and diff-path-triages ten additional blobs, so 37 of
the 51 listed references lack equivalent retained path-level review. The local
capture change is designed to inventory all 51, but has not yet run on hosted
CI. Even a complete patch-path manifest would not prove patch application,
source-tree postimages, effects on selected objects, toolchain-generated object
transformations, surviving linked sections or applicable notices. Do not infer
complete source, notice, redistribution or adoption closure from the list,
output alignment or path overlaps.

The exact Android API 35 x86_64 selected-input artifact records the installed
NDK `sysroot/usr/include/c++/v1/regex` header at SHA-256
`2ea7d95853a15ef16925668750ccdface9deead18c79fb3e8064447ff326d982`
(`vcs-read/793221f35a6e416a9e8b95cb3ea25c91`). A byte-backed comparison against
the exact r28c AOSP prebuilt at
`platform/prebuilts/clang/host/linux-x86`, tag `refs/tags/ndk-r28c`, path
`clang-r530567e/include/c++/v1/regex`, resolves Git blob
`970de6af11cc6811d2aa8ce2867016c1c657fdc4` (`mizu_fetch/413c4d4254f89ff3e7cd53c24ea1fc5d758ad0606f6dbe6a2684077726c36540`).
The full Gitiles response decoded to 213,476 bytes and independently hashes to
`2ea7d95853a15ef16925668750ccdface9deead18c79fb3e8064447ff326d982`, matching
the selected input exactly (`mizu_fetch/d2dee10f28e0d3cf4ed58710e5c334119b401a628b354670e3768d35ec9df1a4`,
`experiments/bb87085e24204e9a8dfb0a7b94a2a1a9`). This establishes byte
identity for this selected header input with the public r28c prebuilt file.
It does not bind any archive member to its source. The LLVM `libcxx/include/regex`
file at the `BUILD_INFO` source revision `97a699bf4812a18fb657c2779f5296a4ab2694d2`
hashes to `897795afd99ac6fea51498ab5bdcdfac55bfd652e82200e8a0fe8a3d9ea35451`
(`mizu_fetch/44ff63e9f6a9e3115b9cd5a5dbfe013c34c3d93732203ef51cc3ac70198ef742`,
`experiments/2a01d8a4a62b4d45a9c448f3db334606`), while the file at upstream
commit `e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562`, named by the regex patch,
hashes to `60ae1433a22fac00ed0935778d1f3fa7e33b37e99aa33e1907273fa02fdd685a`
(`mizu_fetch/d681c8b6981951da65b7055c52e033a8aa250a7b18dfd44357de8bd296785fd8`).
Both differ from the selected header as unmodified files. In a bounded
isolated experiment, the exact `libcxx/include/regex` diff section from the
pinned `llvm_android` patch blob (full patch SHA-256
`4ff1cd2a122ecafc3d8920386bc3387b22c9b01e541931f9096b0f3d1047849d`,
`mizu_fetch/a60795358ad8d7f07ddc5085b1e55cfc73e8f1cecfe1a5379b1a8c08b475e8e7`)
was applied to the exact `97a699bf4812a18fb657c2779f5296a4ab2694d2` source candidate. The section hash is
`df98c2d11858c0494487c2264408a172e875c625c07ac9f1c3d80f627a84c8b4`; the
complete 212,825-byte source hash was verified as
`897795afd99ac6fea51498ab5bdcdfac55bfd652e82200e8a0fe8a3d9ea35451`
(`mizu_fetch/95e89aab16d02da55096c29288014cca0be38cdca33b7ceecce5f1e4834a059a`).
The resulting 213,476-byte postimage has SHA-256
`2ea7d95853a15ef16925668750ccdface9deead18c79fb3e8064447ff326d982` and Git
blob `970de6af11cc6811d2aa8ce2867016c1c657fdc4`, exactly matching the selected
installed/public r28c header (`experiments/563b00d934af4ea686a9bccfd3c9c2bc`,
`experiments/05b52d485eed490eb535ae02c95b7960`). This establishes the exact candidate patch postimage for the installed header;
the source-info record above also reports successful application during
toolchain source preparation. Neither observation shows that the runtime
builder consumed this header when building a captured archive object, and
neither is an object-source mapping.
Applicable archive-member notices, redistribution authorization, surviving
code, and device behavior remain unresolved.
The Android CI workflow now requests compact DWARF reports for all four
map-selected NDK archives: 26 `libc++_static.a`, 15 `libc++abi.a`, five
`libunwind.a`, and one compiler-rt member (the exact manifest is
`vcs-read/ac920c4c37704eeaa6b7b7a2521749c2`). Each archive is captured
separately with configured bounds of 16 MiB selected member bytes, 64 MiB
DWARF/listing output, 32 MiB line-table output and 120 seconds. The report
retains sanitized compile-unit/source-path clues and any DWARF line-table MD5;
missing MD5 stays unavailable and is never synthesized. Malformed or over-budget
output fails capture. Extracted objects and raw DWARF/line-table output are
temporary and deleted. A DWARF MD5 is debug metadata, not a source attestation
or evidence of build/patch identity, surviving code, licensing, rights or
device behavior.

The expanded 47-member capture completed in Android API 35 x86_64 run
`46972621755` at exact SHA `5a3210c743f86bf3529dc465eb2b63d245952599` (Android
passed; Windows failed and Hy-MT3 was skipped; status `vcs-read/444358e5850d4382bd9d3b8d97a48fce`).
Its normalized archive manifest (5,685 bytes, SHA-256
`7990f300485b537f303326c34004ef018e7cd3cb9177c3881549271ec7d3a78c`,
`vcs-read/7242484165fb4981bfb2649a160b46c0`) lists four NDK archives and 47
selected members and records link-map SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`. Four
bounded `ndk-member-debug` reports share that manifest and link-map digest:

| NDK archive | Archive SHA-256 | Members | Members with compile units / line tables | Line-table file MD5s |
| --- | --- | ---: | ---: | ---: |
| compiler-rt builtins | `82419d3e4735288342b2042c7418c3f49e352a721f43ce3966918a835580326a` | 1 | 0 / 0 | 0 / 0 |
| `libunwind.a` | `a1d9a8a7242c22c32c1ce57108f2c4f6687f4af5c0526b207e394f2099e8482a` | 5 | 0 / 0 | 0 / 0 |
| `libc++_static.a` | `893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099` | 26 | 26 / 26 | 0 / 1,506 |
| `libc++abi.a` | `11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c` | 15 | 15 / 15 | 0 / 313 |

The reports also hash extracted archive members. They therefore provide a
bounded archive-to-member hash join for this probe, not member-to-source bytes,
patch postimages, or a build attestation; component-relative DWARF paths do not
replace those missing links. Report artifacts are `vcs-read/255d2f8ade014ca8a77ef9f608b32764`
(compiler-rt), `vcs-read/ea9fc60b325141e9bcafc8914e1f6c79` (libunwind),
`vcs-read/7b21da4fe9064c708d7f70b3a6b9c85d` (libc++), and
`vcs-read/a4a0419db32a4e7e894bbc9fd1649100` (libc++abi). No raw linker map
or contribution artifact was inspected. The earlier exact reports below remain
historical: they cover all 26 libc++ members and only
`libc++abi.a(cxa_demangle.cpp.o)`. The exact Android API 35 x86_64 probe publication
`e4627bd337029fec04f4af39799566a7b0a7469dd68bad57d6a5c624e9469d16` / SHA
`5752035ff2adb68a51b78c020f1d52ec7d5be1ba` additionally captured only
`libc++abi.a(cxa_demangle.cpp.o)` into
`ndk-member-debug/libcxxabi-demangler.json`. The sanitized report is 14,944
bytes (SHA-256
`7dd2e92b9d477770e78f178efc00036c64154ddfabcdceedbf1cb3126ad1c17`, pages
`vcs-read/1ee9e785319f47019eedc06df22a2b4b` and
`vcs-read/cd540580aa0b42edbb2f1de49ce63f58`). Its `archive_manifest_sha256`
matches the exact 5,417-byte selected-member manifest (SHA-256
`2cafd537db2a905e0cb4a746ae365a38c0f4c74aaf5e4bf45ff3772e140c27fc`,
`vcs-read/75b1787d57d04335946967b739a6eed7`), where the `libc++abi.a`
archive (2,792,306 bytes, SHA-256
`11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c`) lists
`cxa_demangle.cpp.o` once. The report binds the same map SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd` and size
4,660,773 recorded by its 96-byte sidecar (`vcs-read/ba0e778911104ed9aa05e3f92018ac4c`).
It records the extracted member's in-memory SHA-256
`8807afd3edd4b1dd569cefe42bfc7596060fdd7313a46003632db2d62a492930` and size
2,158,776; one compile unit names component-relative
`libcxxabi/src/cxa_demangle.cpp` (producer `clang version 19.0.1`), and one
line table contains 69 file entries, with zero MD5 checksums. The report retains
only sanitized component-relative or relative-name paths, including
`libcxxabi/src/cxa_demangle.cpp` and
`libcxxabi/src/demangle/ItaniumDemangle.h`; absolute paths are not retained.
Tool output (8,538,151 bytes), line-table output (1,212,242 bytes), and member
bytes remain under the configured 16 MiB, 8 MiB, and 8 MiB limits respectively;
the elapsed-time limit is 30 seconds. The CI check passed in run `42515261841`,
job `128836792623` (`vcs-read/fdd6c0cbcb9b423ab5f26928b9b85175`). The reduced report and bounded capture summary are retained; temporary objects
and raw tool output are deleted.
This DWARF capture narrows provenance only: it does not establish exact
source-byte identity or per-member patch state, surviving linked sections,
notice applicability, licensing, redistribution rights, device behavior, or
adoption.

An earlier exact probe publication
`bc2b91c46c59e6aa402d10d236c8fdd87d2343d8e4051fc7f4a917ad25329e70` /
SHA `48a430f888442ed162987ac2b349ab5a4f59161b` retained a libc++
member report with the same archive and link-map digests: 26 members and
compile units, 1,506 line-table entries, and zero MD5 checksums
(`vcs-read/9fb0ea5873264f4281718d2f805b4bbb`). Its libc++abi report
records the selected `cxa_demangle.cpp.o` SHA-256
`8807afd3edd4b1dd569cefe42bfc7596060fdd7313a46003632db2d62a492930`, one
compile unit and 69 line-table entries, again with zero MD5 checksums
(`vcs-read/1b776b1c3dc84be09b9ba22ba3837acf`). The exact patch-source
manifest states that it retains metadata for four selected patch blobs,
not raw blobs (`vcs-read/e1a1076b709d4ea1b736e168e936dc7e`). These current object hashes and path clues still do not bind archive objects
to exact source bytes or show that the corresponding member compilation
consumed a patched source/header postimage.

The historical separate Android smoke log reports emulator-only loader rejection
and one `Bonjour.` sample (`vcs-read/ebd8643b34544a958045fe6b1802c8b0`), not
translation quality or physical-device coverage; current runs retain only the
normalized outcome flags described below. The exact Windows provider capture remains
one CI-runner observation, not redistribution authorization. The operator
confirms no Visual Studio license entitlement or agreement, no basis to
redistribute Microsoft VC++ runtime DLLs, and no Windows runtime distribution
path is chosen (`operator/kotoha/a-e1ceeae8-r1-1794137634`). Engine adoption
remains disabled.

The detailed archive/member inventory below is historical evidence from exact
publication `20ab85fc177a5dfa821f148cda27dac71473b5e51b486c4e87f9b887f67d9785`
/ SHA `59cdc16f38ab3d18cf5a91aeff383b168e7792c4`. The newer exact archive
manifest and DWARF line-table report are summarized above; this historical
inventory remains evidence for the bounded source-list and terms analysis, not a
substitute for the current report.

The earlier `android-api35-x86_64-engine-probe` artifact includes the map
and a link-map-bound archive manifest. The complete manifest is
5,417 bytes, with locally verified artifact SHA-256
`77989f7a3172bedbd86b23a6f7fa2f5ab4dccef696ebe2657cf1dcad13df09fd`
(`vcs-read/a0174cd30958445f915a379412d958c5`). Its declared map size/hash
(4,660,773 bytes; SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`) matches
the exact publication's 96-byte sidecar (`vcs-read/35b02c94bd924b7bb8025017857f67e0`).
This confirms internal manifest/sidecar agreement, not an independent re-hash
of the 4.66 MB raw map, which has not been fully assembled here.

The manifest records the following archive files and exact build hashes:

| Archive | Bytes | SHA-256 |
| --- | ---: | --- |
| `libggml-base.a` | 10,016,748 | `b3012c80945ae3880599bddbd5a70a0f239d76752b16cb06f34e37aab7ba94bf` |
| `libggml-cpu.a` | 8,072,970 | `303132d570d054729a74ec1d1c7023ecacc31e0c52779d527e4c9002e2544110` |
| `libggml.a` | 823,710 | `c05c0b4b2a4880e613862fdafe5d79080f1f760587509f11792c74fedd895be4` |
| `libllama.a` | 83,403,538 | `665926e6210e5b33d291e9e7efd5b2114204d58552616295f8168c04eabeab43` |
| NDK `libclang_rt.builtins-x86_64-android.a` | 303,678 | `82419d3e4735288342b2042c7418c3f49e352a721f43ce3966918a835580326a` |
| NDK `libunwind.a` | 94,182 | `a1d9a8a7242c22c32c1ce57108f2c4f6687f4af5c0526b207e394f2099e8482a` |
| NDK `libc++_static.a` | 14,336,094 | `893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099` |
| NDK `libc++abi.a` | 2,792,306 | `11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c` |

The manifest identifies selected members, including both `libc++_static.a` and
`libc++abi.a`; the four NDK archives name 47 members (1 compiler-rt builtin,
5 libunwind, 26 libc++, 15 libc++abi). Neither the manifest nor archive hashes
prove which linked sections survive or close licensing.

### Official r28c build record and prebuilt archive identity

The official `android/ndk` r28c release API lists the Linux distribution
archive `android-ndk-r28c-linux.zip` as 722,261,334 bytes with SHA-1
`a7b54a5de87fecd125a17d54f73c446199e72a64`, and has no GitHub release assets.
It provides no per-file checksums or member manifest for the four runtime
archives (`mizu_fetch/dba72d9588166625f16e24552e206efafd9ebf467af4c88795e2dd7b227d1581`,
`experiments/2f6a7559b8e64b2fbf288abc5c09b862`). This whole-package checksum
would identify their bytes only if the exact downloaded ZIP were verified and
its contents tied to the installed package; that package-level comparison has
not been made here. The file-level matches below come instead from the official
r28c Gitiles prebuilt tree and the probe's computed Git blob IDs.

The official `platform/prebuilts/clang/host/linux-x86` tree at
`refs/tags/ndk-r28c/clang-r530567e` contains `BUILD_INFO` and
`manifest_13624864.xml` (fetch receipts `mizu_fetch/3aba4abb8040e8e9f2da4c9443c00dd2ff66c1d26863c389a7dc1034aa76fdd4` and
`mizu_fetch/37299249291ad581e35c2ace231111b9d3478f81419b977ead2022159bd14752`).
The bounded `BUILD_INFO` inspection records build ID `13624864`, branch
`aosp-llvm-r530567`, `build_type=submitted`, and source revisions
`toolchain/llvm-project=97a699bf4812a18fb657c2779f5296a4ab2694d2`,
`toolchain/llvm_android=e727bfb014bd436f581a66a450c939a6983a1fc3`, and
`toolchain/common=0bce8b062126242872e9f3fc66760d3f76773c49`
(`experiments/268c2dbd59a14bcead0c14a9a838f337`). `BUILD_INFO` also pins a
Docker image digest `sha256:84e96344ba21d8975e3eb1ae87d913729f2e0734d6a0f26c367b6f4ced3c086d`
and has an empty `build_configs` map (`mizu_fetch/595aab0ee3bfc3608572e46c23eb8e76fa1c92d93497417e6d1884dced7be357`). The official `BUILD.md`
rebuild route syncs a named manifest and supports rebuilding a particular
toolchain (`mizu_fetch/b90aad88d722d497243b86972572f68eee92363ba3c254dd0e22e2d9b14876dc`;
`experiments/50d7e4d44d3d43e3bbe31215031c4aa9`). This is official
build-input/rebuild provenance. The exact r28c `clang-r530567e` Gitiles tree
`406dd8eac79e1e3111b04e6e5ded14bc2a251763` lists `BUILD_INFO` and the source manifest but has no `logs/` entry; its
`BUILD_INFO` has `last_logfile: null`, an empty `build_configs` map, and no
archive/member/object/hash/compile-command fields
(`mizu_fetch/03e9d2a2697de7b8334211fe384887966b8ead747d0df58e6529873b5ad35133`,
`experiments/f44a907179964352b4bbc68dea02bb49`; earlier recursive scan
`experiments/9ca5cd1b929645f98739c7f32ab12a25`). The manifest supplies no
archive-member-to-source map, and these public records contain no per-member
build attestation. This bounds the published tree; it does not rule out
non-public logs or separate build records.

The pinned `llvm_android` builder source declares the intended NDK libc++
configuration. `DeviceLibcxxBuilder` includes an x86_64 NDK config
(`platform=false`, `hwasan=false`, `noexcept=false`); `AndroidX64Config` defaults
to API 21 and target `x86_64-linux-android21`. Its C/C++ flags include the target,
function/data sections, `__BIONIC_NO_PAGE_SIZE_MACRO`, and file-prefix mapping.
The libc++ builder adds `-fdebug-info-for-profiling`, the two LLVM FS-
discriminator flags, and `-DHAS_THREAD_LOCAL` for C++. It composes those flags
with the NDK sysroot, enables position-independent code, sets `RelWithDebInfo`,
and builds separate NDK
`libc++_static.a` and `libc++abi.a` outputs with ABI namespace `__ndk1`
(`mizu_fetch/1efd35fffcb8a201e7361500ea3a391a403016e8d6d22f64b21da6221d881912`,
`mizu_fetch/1e5e2527933b57b0d859614d4a2c636d73869071eca89ba8663ee65688cc026f`,
`mizu_fetch/7f278ecde8a942f071f89c28ab607b2e5c2f5f885a6e149913dec0f787cb4f86`;
bounded inspections `experiments/b6f07362db8c4900afd628ff592ef5d7`,
`experiments/12189b92b73248c19723dc628a760e67`,
`experiments/fe0d7a38246647238bfd6c9e9a496926`). This narrows the expected
source-build settings, but the captured release record
provides no original per-member compile command/database or source-to-object
attestation; `BUILD_INFO` records no build-config overrides (`build_configs: {}`).
The pinned `BUILD.md` gives a manifest-based full-toolchain rebuild, and pinned
`do_build.py` has a `--build` filter for named builders; its runtime path invokes
`DeviceLibcxxBuilder` (`device-libcxx`). That builder covers multiple runtime
configurations, not an individual archive member. This is a plausible public
candidate-rebuild route, not evidence that the captured objects followed it or
that a selected member is byte-reproducible. Its dependency closure and actual
targeted output were not exercised (`experiments/87a8dfb674ac4db295036f300c0a70df`,
`experiments/5d5e1a2503934d09844ae8a396d40dd9`,
`experiments/fec9725adc0d4ea1b94f975547ee36a1`,
`experiments/6b910f837d55450e8c6d44e6af28e5d4`). `BUILD_INFO` source revisions,
container digest and empty config map were independently decoded from the pinned
record (`experiments/88753b0631824620aba66ee97cf3d4ce`).

A bounded rebuild preflight selected `libc++_static.a(regex.cpp.o)`, whose
candidate source/header overlap is documented below. The official recipe and
builder source do not make host Clang a valid substitute for the NDK build.
Fresh isolated checks found only Debian Clang 14.0.6 targeting host x86_64; no
Android SDK/NDK, NDK compiler/binutils, `llvm-ar`, `llvm-dwarfdump`, `llvm-strip`,
Docker/Podman, pinned LLVM checkout or compile database were available
(`experiments/d409a0d6364f4066bcf763259db34985`,
`experiments/7de500b43d8640a8a313444613f1b4a7`). The cited probe's
`selected-commands.txt` is an engine-probe application build artifact, not an NDK
libc++ source-build command database (`vcs-read/d597508867784bdbb4ba70d0c9d2a89d`);
its patch-source manifest contains only hash/size/Git-blob metadata and says raw
patch blobs are not retained (`vcs-read/7386b884e33b49c6b94a82a48f2d61b1`).
No object was rebuilt or compared. The exact selected-header/candidate-
postimage match and builder-reported source-tree patch record are relevant
provenance evidence, but they do not identify `regex.cpp.o` source bytes or
prove that its runtime-builder compilation consumed the postimage.
A targeted rebuild in the pinned source/build environment, with its generated
command, source/patch postimages, and comparison to the captured member digest,
would be needed to advance that claim; a matching rebuild would be reproducibility
evidence, not a signed attestation of the original build.

A June 2023 NDK issue discussion about prebuilt libc++ (NDK issue #1894, fetched
as `mizu_fetch/1d7a64911c4a5062a30c0d63eb61fa82d3ffc8ef87b740ae2651eb35110b9bbd`,
SHA-256 `516e88f9b0d7e04a6c6bd5ea4b6fcfc0129904f19d55335ad218388302e8781b`)
contains a contributor's clarification that `clang_source_info.md` covers the
whole toolchain and a collaborator's direction to rebuild from pinned sources
using `llvm_android/patches/PATCHES.json` and `patch_manager.py`. This historical
issue discussion is context, not an r28c per-member build attestation; it
does not establish the source bytes or patch postimages of any captured archive
member.

The same r28c prebuilt tree lists the probe's four x86_64 NDK archives: the
libc++ files under `android_libc++/ndk/x86_64/lib/`,
`libunwind.a` under `lib/clang/19/lib/linux/x86_64/`, and
`libclang_rt.builtins-x86_64-android.a` under `runtimes_ndk_cxx/`. Its Gitiles
blob IDs are `b5416bc9c2e386d7f0c4561d8cca99d397cda14f`
(`libc++_static.a`), `dab6da029cdfac8c822954bd4be98e3dfcbcb896`
(`libc++abi.a`), `8150ca0f28c986030276ba92bf1808c4691f73a9` (`libunwind.a`), and
`b681ebb13e6c285dc6516496817c68bed2e410ba` (compiler-rt builtins)
(`mizu_fetch/07f94b7b37fb9d2945c9e3b9a550723943181ba0230120861b1e8235862552a4`,
`mizu_fetch/f9a3ae40f139f6f2dedb0c7dd3260a4baccb642f1786fe8489d581c4903f4eb4`,
`mizu_fetch/26eb96c3527d1d71afc823faa2aaa3c05bde17ae28252ecfa39866e44be5fcb9`).
Bounded experiments decoded only the two smaller upstream archive responses in
memory: `libunwind.a` (94,182 bytes) and compiler-rt builtins (303,678 bytes)
have Git blob IDs and raw SHA-256 values matching both the r28c tree and the
installed NDK archive manifest (`experiments/3a0bd1e667174204a688138f9b9da2b2`,
`experiments/aac0c54a002b4c6faa63a45f9a80f00c`; installed manifest
`vcs-read/ea337517054446ce9609fb934cb61c55`).

The exact Android API 35 x86_64 probe on publication
`6b063c4cfa0d0975e22b040e481e7161ed209b0e0422f363da076dd29ebaefc6`, SHA
`6ffeca67764e7c511354ed4faca6b38cabf0e6a9`, passed job `132428311196`
(`vcs-read/bc119bf590cc4a3bb724520110f0cc25`). Its 5,685-byte map-bound
archive manifest (`vcs-read/d6ab90447df646c08b737d4d3728e6f3`, local SHA-256
`ea60cf181d7239b914c79f4b73d945bfed696e90e845ca39340d6a582be333b9`) records
all four NDK archive sizes, raw SHA-256 values and locally computed Git blob
SHA-1s. Those four Git object IDs match the official r28c Gitiles entries listed
above (`mizu_fetch/5c6462635a572f8f9defb1ea300ab28140c50b5a160319740f2de9f4ad7c5189`,
`mizu_fetch/0f6f33370603d110dde18ae053776ee33c986dbfe81a115f6aa960d632ebe311`,
`mizu_fetch/e3c1c3758496b2171ad68f922a3999145c4b1899f4dfb1cdfc8224c15cb86d5`).
The capture computes each Git blob ID over the exact opened NDK archive bytes
with Git's `blob <size>\0` framing (`commands/66cb95a3c42d4a01b09c0f946816d254`),
so the full archive files are bound to those official Git objects for this
probe. The manifest lists 47 selected members, but it does not map individual
object bytes to source, establish patch application or surviving sections, or
settle applicable notices, licensing, redistribution, device behavior or engine
adoption. Archive/member bytes are not retained.

The exact r28c `clang-r530567e` prebuilt directory also contains `NOTICE`. Its
Gitiles entry is blob `b051002f8a69f553700ee907ccd3c56d9a2c6c8e` (130,424 bytes;
raw SHA-256 `f96f763beb66a7ba7a667647fc64c0226ace875e590c831fdd9579ec1c1d91e1`;
tree listing `mizu_fetch/c9beeed1b886f311ecde33c9efaa3fddcce29fe7f40fdc5a687d49dc35096ff7`,
fetch `mizu_fetch/2245ec8584030417585ce3c47c5ced281a7793a13e8eb170e839677140f4cc21`,
identity/content checks `experiments/32b36532f4824e37821e1193ffe2320d`,
`experiments/ed3e7e323f194293beb6f26bed04b45f`,
`experiments/951d2524f3fb44fb80ea5ce920b97162`). The file declares the LLVM
Project under Apache 2.0 with LLVM Exceptions, includes third-party and legacy
University of Illinois/NCSA license material, and explicitly says compiler_rt,
libc++, and libc++abi are dual licensed under the University of Illinois
“BSD-Like” and MIT licenses with their full texts included. `libunwind` is not
separately named there; its `LICENSE.TXT` at the compiler-reported LLVM source
revision gives the same alternatives, but remains source-candidate evidence,
not a selected-member binding. A byte comparison finds the candidate's complete
NCSA and MIT license blocks, including the corresponding copyright lines, in
the package `NOTICE`, but not the libunwind-specific dual-license preamble
(`mizu_fetch/8515affa1d4bedf47569d3dc3ca69418d9dac6433b46fffd91f1d67394ed6fa7`,
`mizu_fetch/9dbf4c00e327e89ba08d237525c7863ffeb23f3e6031b0fcd242e22943e7b675`;
`experiments/1ee1be639e1e4fe1b9f7133d4330a4c0`,
`experiments/930e6878d9fc48419ff6816bf31a159f`,
`experiments/6c05e3ef2e02424d88ebb9c59671db2c`). The full text is present but
not attributed to libunwind. This is stronger public package-level notice
evidence because the notice and all four byte-matched archive entries share the
exact `clang-r530567e` tree. The pinned root listing also carries empty
`MODULE_LICENSE_APACHE2`, `MODULE_LICENSE_BSD_LIKE`, and `MODULE_LICENSE_MIT`
markers, but does not map them to individual archives
(`mizu_fetch/1a7512161ea21f9937f0216dfde3528b7afae254c5477a92ab23ce65fe20f232`).
The x86_64 libc++ and libunwind archive-directory listings contain only archive
blobs, with no adjacent component license files
(`mizu_fetch/2e246ca30b64907139a45740f40f8abee66f3a5265f1f65689d9f454837133a0`,
`mizu_fetch/5673b5ce8eb36099aede95334fdc4e8bb058b8d2b510c799f35c805626b49935`).
These package-tree entries do not identify selected object sources or prove
which source-revision patches/license alternative applies. The whole NDK ZIP
checksum remains unverified; no product adoption or user-facing notice set is
approved.

### NDK archive-member source terms (partial)

The exact manifest's four NDK archives name 47 members: one compiler-rt builtin,
five libunwind objects, 26 libc++ objects, and 15 libc++abi objects. Mapping each
member basename into its component's source directory at the compiler-reported
LLVM commit `97a699bf4812a18fb657c2779f5296a4ab2694d2` identifies candidate
source files (`compiler-rt/lib/builtins/emutls.c`, `libunwind/src/`,
`libcxx/src/` including `filesystem/`, and `libcxxabi/src/`). The fetched source
headers at that immutable revision declare
`SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception`; under
[dependency_policy.json](../specs/dependency_policy.json), this is a permissive
branch. The exact Android link-map manifest itself records archive-level hashes
and selected member names, not per-member hashes. The later four-archive capture
records member SHA-256s for all 47 selected objects: all 26 libc++ and 15
libc++abi members have DWARF compile units and line tables with zero file MD5s;
the five libunwind and one compiler-rt members have no DWARF compile units or
line tables (exact capture logs `vcs-read/dcfad3cf41534fd483e245ce22705d19`,
`vcs-read/82275d20cde242f98331cb2f14cabf93`,
`vcs-read/1b23f3d952cb476b8113a87a480079e7`,
`vcs-read/ab7c7f70259d4409a7dc8f4070251a8d`). The earlier cxa-demangler-only
report described below remains historical. Member names and DWARF paths do not
prove source-byte identity, patch application, or surviving linked sections.

For the demangler candidate, the exact manifest lists `cxa_demangle.cpp.o` in
`libc++abi.a` (archive SHA-256
`11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c`, size
2,792,306 bytes; `vcs-read/efd03137e3cc49a78bfbe6462a2d5769`). The immutable
compiler-reported LLVM source candidate `libcxxabi/src/cxa_demangle.cpp` has
SHA-256
`75d8f3ff6fb628bc57508f4c95cc8534e228c085e4e5167c593ea1cf4f703e97`
(`mizu_fetch/de3ddede7537ac4215831d91a33be537c549f63e70d6d341ab11c00e5a67743c`);
its reviewed header declares `Apache-2.0 WITH LLVM-exception`. This is an
upstream candidate source read, not a source-read record for the prebuilt NDK
object. The earlier single-member report records this object's archive-member
byte digest and a component-relative DWARF path, but does not compare the object
with this candidate source. The later four-archive capture includes all 15
libc++abi members, but neither report binds an object to source bytes or a
patch postimage. The separate demangler patch changes libc++abi CMake files,
while the map-bound manifest still lists this member in `libc++abi.a`;
neither fact identifies the configured build-graph effect or proves patch
application. Source-byte identity, surviving sections, exact notice
applicability, and redistribution rights remain unresolved.

The full upstream terms were read at that same revision, including each
component's own `LICENSE.TXT` (SHA-256 values are whole-file digests):

| Upstream record | SHA-256 |
| --- | --- |
| LLVM `LICENSE.TXT` | `8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee` |
| `compiler-rt/LICENSE.TXT` | `1a8f1058753f1ba890de984e48f0242a3a5c29a6a8f2ed9fd813f36985387e8d` |
| `libunwind/LICENSE.TXT` | `b5efebcaca80879234098e52d1725e6d9eb8fb96a19fce625d39184b705f7b6d` |
| `libcxx/LICENSE.TXT` | `539dd7aed86e8a4f12cbdd0e6c50c189c7d74847e4fecc64ce2c6ee3a01da38b` |
| `libcxxabi/LICENSE.TXT` | `e2b35be49f7284a45b7baca8fc7b3ab7440e7902392b2528a457816b5bb2a15c` |

The four component `LICENSE.TXT` files above explicitly state that their
respective runtime libraries are dual licensed under the University of
Illinois/NCSA and MIT licenses, and include both full texts (compiler-rt
`mizu_fetch/3d2a8f7ac3e59993aa44cf5e441d3d15f07d692e2042c1ab476bf757198c415d`,
libunwind `mizu_fetch/f68c9e49188a33a5c3f63512d5784b3c49eb13842bb70464313b2d99800ac706`,
libc++ `mizu_fetch/0aaca30739202814bc07c0236dbc31724d7f620cf0439c0ca3695811701c28a0`,
and libc++abi
`mizu_fetch/8661c9a74fab06b41dfff8e53f3f5d1b3d04fd6ab2d6675398eeea723177dfea`).
LLVM's `DeveloperPolicy.rst` at the same revision (SHA-256
`8f0134f982af6a56c50cbaaa7a806507c2cd9c372a8a12629556fdd4372a512c`,
`mizu_fetch/712c7445714285d00a776951b5a062e280c493a1273754a532ca767954006155`)
states that relicensing is incomplete and contributions are under both the
new license and legacy scheme. The candidate source files' Apache-2.0 WITH
LLVM-exception SPDX headers therefore do not by themselves establish an
Apache-only term set. These upstream source candidates have permissive
license alternatives; this does not identify the selected NDK object bytes or
show that vendor patches and third-party inputs introduce no additional terms.
The Apache exception specifically relaxes sections 4(a), 4(b), and 4(d) for
embedded object-form portions; the legacy NCSA binary-notice condition and the
MIT copyright/permission notice remain alternative obligations whose use and
applicable source subset have not been selected. Exact package-record capture,
member-to-input/section closure, and a reviewed user-facing notice payload are
still required. No product adoption or notice set is approved by this partial
result.

#### Selected libc++ member DWARF (bounded exact-CI capture)

The Android probe's capture rechecks the exact link-map and `libc++_static.a`
hashes, enumerates selected members, hashes each extracted object in memory,
and runs the pinned NDK `llvm-dwarfdump --debug-info` on a temporarily staged
object. The NDK r28c release identifies version `28.2.13676358` and LLVM
`clang-r530567e`; its Linux x86_64 prebuilt tool directory contains
`llvm-dwarfdump` (Gitiles listing receipt
`mizu_fetch/d17b244233de0cf5d7ddfcca89f4b418a3d8a168fcb7e8a2577ae5730e9dddc1`,
entry blob `1132c55545f1a580a3ad3118adcfe55b53adfaa7`). The LLVM 19.1.7
command guide documents `--debug-info` as the `.debug_info` section selector
(`mizu_fetch/29e5c5536faefdcca094d298adaedd86638a91324438742214054f7ef5b082e2`,
SHA-256 `4b6cd335bdaaf9e05f2af1229643d8f3f8ac046631ac65d81bfb0d01789b6d89`).
The corrected command completed on publication
`0f9b59bf92eca25d42bce26015e3254228419da6853def4fe4a7b360f32f19f0` / SHA
`678896ce4c8d9b73ba56d897e0d575e36e67ea7e`. Its exact artifact
`ndk-member-debug/ndk-member-debug.json` is 12,917 bytes, SHA-256
`74e5ef31fd187059f6ee51b293260d0a7c8c856076c2d69d649a6fbca3dd0a5b`
(`vcs-read/e60540330e3248ed9f3ccdfce43e542c`); the capture log confirms 26
selected members and 26 with compile units
(`vcs-read/3807234c23034c0ca3b4f4072427a90c`). The report binds
`libc++_static.a` (14,336,094 bytes, SHA-256
`893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`) and the
link map (4,660,773 bytes, SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`) to the
archive manifest. The manifest is 5,417 bytes, SHA-256
`6be9cfbb85dffc2f419d832fc03f280775a929b62fb0ee3d3cd36ebc48bc2474`
(`vcs-read/18af8b776b514d96a7564c86f094ec89`), matching the report's recorded
manifest hash; its 96-byte map sidecar has SHA-256
`4f1b583fec32579adb492d8cc7bc0769ef46b4fbcc3f1856ab78efbafe558ac3`
(`vcs-read/f97488d99da94752a2e304de9bdc07ba`) and agrees on the map hash.
All 26 records contain a compile unit with a component-relative `libcxx/src/...`
DWARF path and reduced producer version `clang version 19.0.1`; recorded DWARF
output totals 65,517,398 bytes and combined tool output totals 65,518,293 bytes.
The capture retains member hashes and reduced metadata, not raw archive-member objects or absolute `DW_AT_comp_dir` values.

Temporary objects are removed; configured limits bound member count, extracted
bytes, combined tool output and elapsed time. Tool stderr is drained under the
same output budget; only a byte-capped diagnostic remains after C0/C1-control
and path redaction, while successful stderr is discarded. Synthetic tests cover
indexed DWARF strings, the exact `--debug-info` argument, path redaction,
archive/map binding, duplicate members, bounds, timeout and bounded failure
context. An earlier run failed because `llvm-readelf` rejected the unsupported
GNU-style `--debug-dump=info` option
(`vcs-read/3a7f8344b4aa49efa21d9cb6931c835f`); that tool error was corrected and
the exact run above succeeded.

This bounded result shows only that the selected archive-member objects expose
DWARF compile-unit records with those path clues. It cannot establish exact
source bytes, patch identity, surviving linked sections, applicable notices,
licensing or redistribution rights. The separate emulator failure gives no
Android runtime observation; adoption remains disabled.

#### Source-list candidate comparisons at the NDK-reported LLVM base

A separate bounded comparison used the four component CMake source lists at
source-info base `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` (not the
compiler-reported LLVM commit `97a699bf4812a18fb657c2779f5296a4ab2694d2`).
Each of the 47 selected archive-member basenames has exactly one matching
source-list path at that base. This is a unique filename candidate, not proof
that the NDK build selected that CMake target or that an archive member was
compiled from those exact source bytes.

| Archive | Candidate matches | CMake source-list SHA-256 | Bounded comparison |
| --- | ---: | --- | --- |
| compiler-rt builtins | 1/1 | `b62993a0dbad605272194914305ca62ade86e47e49d6ba63b0221609270a4ea0` | `mizu_fetch/27118ae48174bd1058e297d506836d2d7ee6b95c958ae57339bbc67833d3ce69`; `experiments/66281496c5b742d8af5e9d67b99b0746` |
| libunwind | 5/5 | `a806c64195fc9e8bf88a8e3cdfb7701ac354e841873273651cc7f3a09241aa97` | `mizu_fetch/d7b089045a6bbd9801543b8c0227decfb946e8872169c5834cf6b314d73d81bf`; `experiments/388dbc7e3f48416d86dad080e2ee37db` |
| libc++ | 26/26 | `b62aa4a6c2cb2d95cb48872cc4a4fb10568d2b99531b345e8ce499993bfabf87` | `mizu_fetch/7e3089ec7654af05b712824a2f7e76f7c59af5322a4e5b1a6ca14883a0b9b0f1`; `experiments/66b474fa51a34fa599f69bded2dc4133` |
| libc++abi | 15/15 | `c6192d1454baad9a0c3f3ef4e88320e845628c76c8100fd11eaf5327e28fb29d` | `mizu_fetch/428f48da215b3a3b06893bdf01edb975eae5c5ae86d0975e1abfcfa90caba0de`; `experiments/aef9f40ff5384d568ffc6032fe704a13` |

The per-member outputs found exactly one CMake filename candidate for every
member (no multi-candidate basename hits). Candidate paths below are relative
to each component source root:

```text
compiler-rt:
  emutls.c.o -> emutls.c
libunwind:
  UnwindLevel1-gcc-ext.c.o -> UnwindLevel1-gcc-ext.c
  UnwindLevel1.c.o -> UnwindLevel1.c
  UnwindRegistersRestore.S.o -> UnwindRegistersRestore.S
  UnwindRegistersSave.S.o -> UnwindRegistersSave.S
  libunwind.cpp.o -> libunwind.cpp
libc++:
  algorithm.cpp.o -> algorithm.cpp
  call_once.cpp.o -> call_once.cpp
  chrono.cpp.o -> chrono.cpp
  condition_variable.cpp.o -> condition_variable.cpp
  condition_variable_destructor.cpp.o -> condition_variable_destructor.cpp
  directory_iterator.cpp.o -> filesystem/directory_iterator.cpp
  error_category.cpp.o -> error_category.cpp
  exception.cpp.o -> exception.cpp
  filesystem_error.cpp.o -> filesystem/filesystem_error.cpp
  future.cpp.o -> future.cpp
  hash.cpp.o -> hash.cpp
  ios.cpp.o -> ios.cpp
  ios.instantiations.cpp.o -> ios.instantiations.cpp
  locale.cpp.o -> locale.cpp
  memory.cpp.o -> memory.cpp
  mutex.cpp.o -> mutex.cpp
  mutex_destructor.cpp.o -> mutex_destructor.cpp
  new_helpers.cpp.o -> new_helpers.cpp
  operations.cpp.o -> filesystem/operations.cpp
  path.cpp.o -> filesystem/path.cpp
  random.cpp.o -> random.cpp
  regex.cpp.o -> regex.cpp
  stdexcept.cpp.o -> stdexcept.cpp
  string.cpp.o -> string.cpp
  system_error.cpp.o -> system_error.cpp
  thread.cpp.o -> thread.cpp
libc++abi:
  abort_message.cpp.o -> abort_message.cpp
  cxa_default_handlers.cpp.o -> cxa_default_handlers.cpp
  cxa_demangle.cpp.o -> cxa_demangle.cpp
  cxa_exception.cpp.o -> cxa_exception.cpp
  cxa_exception_storage.cpp.o -> cxa_exception_storage.cpp
  cxa_guard.cpp.o -> cxa_guard.cpp
  cxa_handlers.cpp.o -> cxa_handlers.cpp
  cxa_personality.cpp.o -> cxa_personality.cpp
  cxa_virtual.cpp.o -> cxa_virtual.cpp
  fallback_malloc.cpp.o -> fallback_malloc.cpp
  private_typeinfo.cpp.o -> private_typeinfo.cpp
  stdlib_exception.cpp.o -> stdlib_exception.cpp
  stdlib_new_delete.cpp.o -> stdlib_new_delete.cpp
  stdlib_stdexcept.cpp.o -> stdlib_stdexcept.cpp
  stdlib_typeinfo.cpp.o -> stdlib_typeinfo.cpp
```

Representative unique candidates are `emutls.c.o` →
`compiler-rt/lib/builtins/emutls.c`, `UnwindLevel1.c.o` →
`libunwind/src/UnwindLevel1.c`, `regex.cpp.o` → `libcxx/src/regex.cpp`, and
`cxa_exception.cpp.o` → `libcxxabi/src/cxa_exception.cpp`. Each of these four
pinned base source files carries `SPDX-License-Identifier: Apache-2.0 WITH
LLVM-exception` (source SHA-256 respectively
`a4437f3e329a0835adbc7df38e36df12f358d05c073b11813c409f849c2345d2`,
`60713346aa7712b5292e4cc2a05c0d3400296ebe76d7c25d256ee46a7dc2a174`,
`87ce61e6756d2a07a5794ed44df844a4c3e02c5cf91cfcf0d3c6626f7e846643`, and
`eb6c7923d2e8ddc9347410b95981c6b800ccbe251d34057e5fca9069bf99ecf2`). These
are representative source-file checks, not a file-by-file license audit of all
47 candidates. The sole selected compiler-rt member candidate `emutls.c.o` was
also compared at the NDK source-info revision `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`
and compiler-reported LLVM revision `97a699bf4812a18fb657c2779f5296a4ab2694d2`:
the complete candidate files match at 13,660 bytes, SHA-256
`a4437f3e329a0835adbc7df38e36df12f358d05c073b11813c409f849c2345d2`, and each
carries `Apache-2.0 WITH LLVM-exception` (`mizu_fetch/3bb9c49f107b5dd9fba93a4bdfeafe2f7278ecdbc17d80b85313e24bdf993396`,
`mizu_fetch/d687ab5ff4bc2353b7958e7dab2c45d19066d2552c43282e64aa96402048676c`,
`experiments/bd51d804edf348f3b2ef141f42fece6c`,
`experiments/c92e4f78500042b085317ab7cab4aa96`). This identifies only the two
candidate source files and their file-level terms, not the prebuilt archive
member's source bytes, patch state, notice applicability, or redistribution
closure. The component `LICENSE.TXT` files at this base (whole-file
SHA-256 values in the preceding table) explicitly describe their libraries as
dual licensed under Apache-2.0 WITH LLVM-exception and legacy UIUC/NCSA and MIT
options, consistent with the project policy summarized above. This component-
level source licensing does not establish the identity of any selected object
or third-party code and notice obligations in linked sections.

#### Exact libc++ DWARF-path source candidates at the compiler revision

The exact Android report lists 26 `libcxx/src/...` compile-unit paths for the
26 selected `libc++_static.a` members (`vcs-read/04388ed5a7fe4dfa93bd203180c33903`
and continuation `vcs-read/96480eb28e004c5d92f37385d74e50e9`; report SHA-256
`74e5ef31fd187059f6ee51b293260d0a7c8c856076c2d69d649a6fbca3dd0a5b`). Each
path has a unique filename candidate in the source-list comparison above. I
fetched each candidate from the compiler-reported immutable LLVM repository
commit `97a699bf4812a18fb657c2779f5296a4ab2694d2` and reviewed its first-page
file header. All 26 headers state
`SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception`; whole-source hashes
and exact fetch receipts are:

| Candidate source path | SHA-256 | Exact source receipt |
| --- | --- | --- |
| `libcxx/src/algorithm.cpp` | `5965a2ccb91e21d3dbeaa659299e43566a8128d9648743395d1dd14d592ec8a7` | `mizu_fetch/0c632bed3980a362212ec8b928327fea92c12c8bd09a08c6a3a73438b6cfc8be` |
| `libcxx/src/call_once.cpp` | `b01877158f1ba03d107d0e01307bfcd7a26613ccb9f605ca0eb741a6aad800b3` | `mizu_fetch/f8f75ff0cf5896093a14709d98db8b957db52cb706c0b781b4f7b36cc0f50fd9` |
| `libcxx/src/chrono.cpp` | `b4f61b94430171b4d7c3f8f8fa8dbf50b82c8ba8d44d291f06b7bc6cbc25fe13` | `mizu_fetch/0505348618872b7766fb2d4e4991c7e8602792e184a5b6849fbf809261f4a0d1` |
| `libcxx/src/condition_variable.cpp` | `2c2daa42f90592fcd085bec73a99b3db1d4dc0f228622401a25b630f4a2cf57d` | `mizu_fetch/9ea0b3cb0d4dc8382edf884b8a4834e36283fc481727e92c9e41b1f4e0dba207` |
| `libcxx/src/condition_variable_destructor.cpp` | `5ffc3496ccaafcc01a57c854a6e8e9fc15f2ed18008b8a96382603f674f79e08` | `mizu_fetch/d12315537fa0fe9556b9715a4dba72b7cbc0391a504afdcfe975c72f02331faf` |
| `libcxx/src/filesystem/directory_iterator.cpp` | `c6ae3cbb77ca3a6afe0117ce43c87f86ec9855f5dde0e88e3d3b36419dfebc52` | `mizu_fetch/1a81f770bc875beedea96353e16325fa45b54c21c7249276558e684046c3385e` |
| `libcxx/src/error_category.cpp` | `236d878ed42578f1599dae12d0b7b5f44acc146f9f5af2b92f29c5b54008193a` | `mizu_fetch/85222634506a843028e832a5d1e1554338ca511d91b3802677cd95f84894a037` |
| `libcxx/src/exception.cpp` | `a7b7792329befed2fa15e31232329340ae36f4380c76348f895b9ad0e7975e66` | `mizu_fetch/080211102f6696b2d9a34a6816423ae9d23107b9abd64f2eac226bfafea85c94` |
| `libcxx/src/filesystem/filesystem_error.cpp` | `3e33692dbdba317553144222703db6e701138bd9d0148bc421ecf27bcd524381` | `mizu_fetch/1866de76e3a6a49a4bff15e89ac29883ab9dc2c76a95d2535a1a62c359af36ef` |
| `libcxx/src/future.cpp` | `81d9672773eee216b5150cb6004c54a04c30d22c71a3402a25bb9eac1551f8e9` | `mizu_fetch/0339d72c4350693aa7b02c0f48dc807694c1d6544393a936189b66d71e074c83` |
| `libcxx/src/hash.cpp` | `63890063c9f5b28bdfe5168bc2777ccc19586d27a05465f25dfa04ef51e1a6e4` | `mizu_fetch/58c4401aa13597ad4e402cde4edf6669bcde5469925a64a33e531c33f22ea676` |
| `libcxx/src/ios.cpp` | `88be7f1eaf4fdf7d2647de4ed0bceb519bdc41768cf919e28a20c314c8d73795` | `mizu_fetch/a35fd764f33ad43796c4441a17d9636f4d6e5ccc8d6f17b50669bb2110a3caf3` |
| `libcxx/src/ios.instantiations.cpp` | `995a37e2e986af415dd95c5406daa73a7c4f847b16ecd06bd5c621e059096427` | `mizu_fetch/bb6198e44b259880d74861e414eebba89e3b556a9b64933130e754ea72b87e8d` |
| `libcxx/src/locale.cpp` | `fca6ab86c3b16b3660d41ba38360efb3fa5e9f4cbc42186f19556431716d1457` | `mizu_fetch/6cf6c98b138a40f43c0e6fe304c1b69f0069187702258bf4c7fdd1572084e93b` |
| `libcxx/src/memory.cpp` | `f5dd019603cdbe6a03c2caabad2a85a2ff6782f276f5c69ab1c523ab40fa1551` | `mizu_fetch/6cba385804833a48ef619c3651edb1a40747b4ef82ac20f62f9c765161a9ea76` |
| `libcxx/src/mutex.cpp` | `f562a2cda5b2fff8c592e94f225af080916a547cd4c144cba959e8e4e1326fbe` | `mizu_fetch/175922e2be7ad74e66ddf58da4eba0c1837292b978e57d88741ea0f1059c5798` |
| `libcxx/src/mutex_destructor.cpp` | `0940ca95f81440e72ca9919b284b9a1a837b1700e08dbe90d61139240ac57cce` | `mizu_fetch/a1bb6ba1c8497316c3beef22d63801935b49abf9552afa4c4f494f2e6b7dfb61` |
| `libcxx/src/new_helpers.cpp` | `745bd190f8e82539b9896aef7f9a6a32948f2c5313bcbdc836a5f45b518a1399` | `mizu_fetch/4c27b93e6fa06ae8c44dd0408ebf53d64e745f3d43d2aecd07f2828bc25af9ec` |
| `libcxx/src/filesystem/operations.cpp` | `fc33c72864afb24384d76bd0fbed9cb8ea68a6a3218adabe634c94817f326645` | `mizu_fetch/fbdfc762f15c78bb3903dd36d37f725f72bc684f86c6f4f14413527acd656efe` |
| `libcxx/src/filesystem/path.cpp` | `17b89bcf9dd5973ed774fb8559c1f9b917f6b4d659650b482e1bd4f52744e200` | `mizu_fetch/805d34c56cd9910eef68ebcb03e04f9e922880b8ecf962a52d4928709a466f92` |
| `libcxx/src/random.cpp` | `c288b5d9d4cdf253bd867a5572c7aca9a1c93398680b915518f4ae111d82bfed` | `mizu_fetch/4dc684630437aec6c1c0bef0d741776099d61ec8dbc937fa934702c9cdea1447` |
| `libcxx/src/regex.cpp` | `87ce61e6756d2a07a5794ed44df844a4c3e02c5cf91cfcf0d3c6626f7e846643` | `mizu_fetch/8930d5b57de897eaad62e8e4915e648e68715d797b491ff2180857679d0d1a4d` |
| `libcxx/src/stdexcept.cpp` | `3d4cdfcf736eb5cd67d0cb1c406caf8c7b831f7bfd80f13fcb19cb5df18fdaee` | `mizu_fetch/0f115f57dce17053f7681c77e92b5bb74a8fd9cefb384a96e1b269c13f425853` |
| `libcxx/src/string.cpp` | `7fc174817784c4ebd597b5cb494a62c76098eb40aee0949ce22b8233e9476a01` | `mizu_fetch/bb992a8e198cd1cb6543fd6f5d41408319ad5b5679c96b11c043f9617c1350f6` |
| `libcxx/src/system_error.cpp` | `fb570270dcc6749dd2d5bdd078d7b0f0576ffbc0afb2d2e6862a691f53f1c8ff` | `mizu_fetch/efe91ddc59bfe8b60b795419a0282b28cf8222a465f59bb20ad3cfcaaed63e0e` |
| `libcxx/src/thread.cpp` | `74acf68a6c8eb1701e166fc48b4c40a39cf09d29af95bee63d6bbd56401f6a45` | `mizu_fetch/de1b685d3e81b4d1fcf1afcb666abb33a32d604cb3f3ac453c5337834ec27d72` |

The complete LLVM and libc++ `LICENSE.TXT` files at commit `97a699...` have
SHA-256 `8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee` and
`539dd7aed86e8a4f12cbdd0e6c50c189c7d74847e4fecc64ce2c6ee3a01da38b`,
respectively (`mizu_fetch/6b4820014d0c42cde7e151b2fac81332a262a1853668862f9bec7d53960c0f09`,
`mizu_fetch/d7ae0a769b142de0d9ed9070f71d9e80b3bdaf892579b97f8993e39c8c2c2caf`,
full receipts). They match the component-text digests already recorded at LLVM
base `3b5e7c83...`. The source headers and component license records establish
permissive upstream candidate terms under the Apache-2.0 WITH LLVM-exception
and legacy UIUC/NCSA-or-MIT alternatives described above; no license option or
notice set is selected for an NDK archive member. The file headers classify
these source candidates, not the archive objects. This advances source-term
classification for these 26 candidates only. The DWARF paths and upstream
source hashes do not prove that the NDK archive members came from these files,
identify applied source patches, establish surviving sections, or determine
exact notice applicability or delivery. Headers were reviewed for the SPDX
expression; no full body-level embedded-origin audit is claimed.

#### Remaining compiler-rt, libunwind, and libc++abi source-list candidates

The other 21 unique basename matches from the 47-member source-list comparison
(1 compiler-rt, 5 libunwind, and 15 libc++abi) are candidate paths only; unlike
the libc++ set above, this comparison does not have corresponding DWARF source
paths. I fetched the candidate files at the same immutable compiler-reported
LLVM revision `97a699bf4812a18fb657c2779f5296a4ab2694d2` and checked their first
page. All 21 headers state `SPDX-License-Identifier: Apache-2.0 WITH
LLVM-exception`. The table records whole-source hashes and exact fetch receipts;
these are upstream candidate bytes, not proof of archive-member identity.

| Archive member | Candidate source path | SHA-256 | Exact source receipt |
| --- | --- | --- | --- |
| `emutls.c.o` | `compiler-rt/lib/builtins/emutls.c` | `a4437f3e329a0835adbc7df38e36df12f358d05c073b11813c409f849c2345d2` | `mizu_fetch/0747fa5741d19a030bed5e251aad4c782c659a0a5f5399da2230f04015d6434c` |
| `UnwindLevel1-gcc-ext.c.o` | `libunwind/src/UnwindLevel1-gcc-ext.c` | `3bed106de18fec9d1c52cb7bc3d5db89d3225252f3c0312597d159edbbd6e802` | `mizu_fetch/cd146948382aac453eabb4265e8eb23e5cd26009d251cc741896319d44b1e8ba` |
| `UnwindLevel1.c.o` | `libunwind/src/UnwindLevel1.c` | `60713346aa7712b5292e4cc2a05c0d3400296ebe76d7c25d256ee46a7dc2a174` | `mizu_fetch/90aae511bd1080809d5671041e5dae442c9d46e7215c40efa8de914af6aaa0c7` |
| `UnwindRegistersRestore.S.o` | `libunwind/src/UnwindRegistersRestore.S` | `7c66721db60ae08b776119e0475bb4efe6aeaec79dc0386c8cd35cb4aee268f1` | `mizu_fetch/e6e97304ed4c82da03048474d9f3ea08b6cc2bf736147c55164545c44cc14a44` |
| `UnwindRegistersSave.S.o` | `libunwind/src/UnwindRegistersSave.S` | `9c7c51e705f73bb22d8113714a47fe9f1a3b84fe5a9484bb6801578523cabc5d` | `mizu_fetch/cd5f6a5238681674c13f259f2337135a16932ef2bec100d48f511db70e345a93` |
| `libunwind.cpp.o` | `libunwind/src/libunwind.cpp` | `6897d1a337fc38d050b5742f404a623c8988ce9d6a55fe8271c4b7ceee32ef10` | `mizu_fetch/9cfb4cf8b2ed248b676d337eda40624000dc4f88d4cda4fa52e705944d1bb06f` |
| `abort_message.cpp.o` | `libcxxabi/src/abort_message.cpp` | `2891464b7f9273747fe6dd10d9c34e5b07023add80735065965d9f3bfeb8997d` | `mizu_fetch/a582c5c7c9c192e86a45ccde5b5d4fe637415593c98804f900d8cf75a31fa5fd` |
| `cxa_default_handlers.cpp.o` | `libcxxabi/src/cxa_default_handlers.cpp` | `eed7e4752a04198064a8cf15d64495bc854135b8d7bf1b5ec320457f86fe0c8b` | `mizu_fetch/7a35a1faa723569b04b0f50ddfd0a985f29da1fd59685844ac1c59ed69845af5` |
| `cxa_demangle.cpp.o` | `libcxxabi/src/cxa_demangle.cpp` | `75d8f3ff6fb628bc57508f4c95cc8534e228c085e4e5167c593ea1cf4f703e97` | `mizu_fetch/de3ddede7537ac4215831d91a33be537c549f63e70d6d341ab11c00e5a67743c` |
| `cxa_exception.cpp.o` | `libcxxabi/src/cxa_exception.cpp` | `eb6c7923d2e8ddc9347410b95981c6b800ccbe251d34057e5fca9069bf99ecf2` | `mizu_fetch/0edd735ede486316a0053e9e89b3d3295dab576839fa60f1f3c94a034afcccc0` |
| `cxa_exception_storage.cpp.o` | `libcxxabi/src/cxa_exception_storage.cpp` | `320adf288aded3e266bd1b1ef117e714c90d24bc1de607a7c51567ade3f06b9b` | `mizu_fetch/a99a150941474ca1e93f80fbabacdb1680e25e8a257f12791cee9c50b00066f0` |
| `cxa_guard.cpp.o` | `libcxxabi/src/cxa_guard.cpp` | `97dbc2a48acb2233301bd7c11717cda173b23c73e7da64eb1710332c3b19f54d` | `mizu_fetch/7b00eeaa56e0e3f437f5496e91cea30e458c43398f7b722eb77d893ca31f8109` |
| `cxa_handlers.cpp.o` | `libcxxabi/src/cxa_handlers.cpp` | `c95d15e9b6e3f3e3e665a2ca170ebfe87bd323fb498ded9711e32e0633da2892` | `mizu_fetch/e79137a535a9abfc80fc47e9adc0b868f803f931fd79a59ac450267f935e7540` |
| `cxa_personality.cpp.o` | `libcxxabi/src/cxa_personality.cpp` | `57c285728ed943c0168dbbcd244ba5550af673ea7e317c0953eecaa733e7559b` | `mizu_fetch/b2ec27bcf9591ab078a8977dcaed0847422a2262c3a02be78114e3759d393722` |
| `cxa_virtual.cpp.o` | `libcxxabi/src/cxa_virtual.cpp` | `ac1a29d1c9d4fa78d69e209879f61abeb65e1614d1cdd7271d2f386737a4d2a3` | `mizu_fetch/1e7a45d1f98ad1d6c72623ac8cdce736f60342ba0942964a13a73f08d4c4c97e` |
| `fallback_malloc.cpp.o` | `libcxxabi/src/fallback_malloc.cpp` | `b68232eb83588c20e28acf706703a5e9769c63adbeb2c6594ce4c0be5634a011` | `mizu_fetch/125ec3afb533c419425887577c2193b93a2700fef7ba8c7612d034ea071ced28` |
| `private_typeinfo.cpp.o` | `libcxxabi/src/private_typeinfo.cpp` | `55fb71fdd633e1c0f7b4bccba5b947bd03c1498f9cb5f79f162c58efc34342c3` | `mizu_fetch/b2f9fd6335334449e8fa234afc2054fb7be7937ee3b4256aa0fbe15bb81efd06` |
| `stdlib_exception.cpp.o` | `libcxxabi/src/stdlib_exception.cpp` | `d609597f8f536fec59f7afa2dbd352c69a9b50ce8aaf85082fd1fbad08c79a25` | `mizu_fetch/e8fe2b54f261e8c8fcfa0540d2383379734c8c2417187fc6929d76b62fcca295` |
| `stdlib_new_delete.cpp.o` | `libcxxabi/src/stdlib_new_delete.cpp` | `eba213003682944709bcfeb8278da1327be01cf2620146ed9aea412ad04b6c69` | `mizu_fetch/de9838572f759a45e5809896f07c567c42848783dd2f9c060efaedb432c0a87c` |
| `stdlib_stdexcept.cpp.o` | `libcxxabi/src/stdlib_stdexcept.cpp` | `8539fc8929cd9a166a74fe04ef81472e7a6d507f4422f991963867fbda1f256a` | `mizu_fetch/9444fbc55fe08bdd7e31959ffd4ba96cea3ec06641cec6831b5bde9871329bbf` |
| `stdlib_typeinfo.cpp.o` | `libcxxabi/src/stdlib_typeinfo.cpp` | `5d0b584b9341eb49ea5e640a475dc690d44b0770712222e2667185b1e814367f` | `mizu_fetch/9ee3ffe94f07f36e30e43c94d9298bee310e5555dcf1e15bc84396d0e4ad119e` |

The three component license files were also fetched at this LLVM revision;
whole-file hashes match the component digests above: compiler-rt
`1a8f1058753f1ba890de984e48f0242a3a5c29a6a8f2ed9fd813f36985387e8d`
(`mizu_fetch/ce51531af43620f97822207b6c534da77fe8ce145658188321f98dc65fb73aa5`),
libunwind `b5efebcaca80879234098e52d1725e6d9eb8fb96a19fce625d39184b705f7b6d`
(`mizu_fetch/7cb3352abf0bd66c53ca7a31e3088a0e36f9509b6f63314aa05344d3b8dd9f17`),
and libc++abi `e2b35be49f7284a45b7baca8fc7b3ab7440e7902392b2528a457816b5bb2a15c`
(`mizu_fetch/95e37edcb4ace56559ee4afe6995221ce72c3f8e4b5b892579f698d4c5f5977b`).
This extends the header-level candidate classification to all 21 files only.
For the six compiler-rt/libunwind candidates above, a bounded case-insensitive
whole-file marker scan verified each recorded SHA-256. All six had `license`
markers only at lines 3–5 (including the SPDX marker at line 5); searches for
`copyright`, `permission`, `warranty`, `third-party`, `attribution`, `all rights
reserved`, and `redistribution` found no matches. Experiment records are
`experiments/a3eee9c674384e7cbad913c7cf408941` (emutls),
`experiments/fd75ff5c5bde48ed9ffa10ea3cd19201` (UnwindLevel1-gcc-ext),
`experiments/aeef02ad8a23491bb944fdd6dd067406` (UnwindLevel1),
`experiments/ae066bc038a2449f9427f573a84d61ea` (register restore),
`experiments/28068c546bb440899d4335dc986173d0` (register save), and
`experiments/11782a98d0934ae498ab986afadda1f1` (libunwind.cpp). This bounded
marker scan is not an exhaustive embedded-origin or legal review. Matching
paths and permissive SPDX headers do not establish object identity, patch
provenance, linked-section survival, notice applicability, or redistribution
authorization.

The NDK `move-cxa-demangle-into-libcxxdemangle` patch changes the libc++abi
build graph, and the exact map still places `cxa_demangle.cpp.o` in
`libc++abi.a`. The source-list comparison does not reveal the configured build
option or explain that archive membership. None of these candidate matches
closes patch application, member-source identity, object-section survival, or
license/notice applicability. The complete artifact inventory for publication
`e4627bd337029fec04f4af39799566a7b0a7469dd68bad57d6a5c624e9469d16` / SHA
`5752035ff2adb68a51b78c020f1d52ec7d5be1ba` on branch `mizu` was read across
five pages through EOF (`vcs-read/7aaa1fb2bed648bba54c4120a6295786`,
`vcs-read/d3ca0ff2fdb4412a8fe805d62aab2930`,
`vcs-read/ada10b93210d4151b78cb621a325e179`,
`vcs-read/04d35e83d0fe43039f50ace70b6f9ec8`,
`vcs-read/76d447e2d5db46bd884cfd7df01f2a59`; final `next_cursor` is null).
It retains sanitized member, map, compiler-input, patch and terms records and
installed notice files, but no raw NDK archive or extracted archive-member
object. The exact terms manifest (`vcs-read/c18e682607434ec9932c5fdfc1a19836`,
2,735 bytes, SHA-256 `6a92040adc41f19068e0e621c0e0b17ff00f6d55d77423312cb7edc61740bff8`)
explicitly limits its scope to package metadata and candidate license/notice
files, not legal classification or member mapping. The installed `NOTICE` and
`NOTICE.toolchain` therefore remain broad candidate records; in particular,
their GPL text is not evidence of either applicability or irrelevance to these
members. The Flutter LicensePage currently exposes Unicode and crypto notices
only. It is a suitable user-facing surface for a future reviewed notice set,
but no NDK notice payload is packaged and the exact required subset is
unresolved; adoption remains disabled.

**Dependency-policy cross-check (2026-11-19).** The exact manifest
`android-api35-x86_64-engine-probe/build/engine-probe-android/ndk-terms/manifest.json`
was read in full on `mizu` SHA `5752035ff2adb68a51b78c020f1d52ec7d5be1ba`
(`vcs-read/3c11c69bdbe14f379b2139130f173182`, whole-file SHA-256
`6a92040adc41f19068e0e621c0e0b17ff00f6d55d77423312cb7edc61740bff8`, 2,735 bytes).
It contains ten records with only `path`, `bytes`, `sha256` and `role`, plus
target/bounds and a `capture_scope` that explicitly excludes legal
classification and selected-member mapping. The dependency policy requires
`license_expression`, `selected_terms`, `term_classifications`, `source`,
`content_digest`, `notices` and `distribution_scope` for a component. This
manifest supplies at most `source` and `content_digest` for the captured files;
the other five fields are absent for all ten records, so none can be entered
into an allowlist from this artifact. The broader classifications in this
archive (root MIT, YaRN, ggllm, Z-algorithm, Arm MIT and candidate NDK SPDX
headers) remain prospective source/branch findings, not a member-to-notice
mapping. Unknown classifications fail closed, and adoption stays disabled
until exact selected-member identity, complete term evidence, pinned notice
text and a user-accessible delivery plan are recorded.
For the six retained selected-source classifications in the Terms, provenance and notices table, `notices` is also unsatisfied: `lib/main.dart`, `pubspec.yaml` and `test/licenses_test.dart` register and test only `Unicode Bidi Data` and `crypto`, with no engine notice payload mapped to any component.

**Single-component field check — generated Unicode data.** For the candidate
`src/unicode-data.cpp` (SHA-256
`5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`), the
retained evidence already identifies the expression `Unicode-3.0`, the selected
Unicode License V3 terms and their permissive classification, the candidate
source path and its content digest. The concrete policy gap is the `notices`
field: the bundled app notice uses copyright `1991-2026` for Kotoha's separate
`Unicode Bidi Data` projection, while the pinned Unicode 16 audit reference uses
`2001-2024`; neither is bound to the engine table's historical producer or
registered as a distinct `Unicode Engine Data` component. `distribution_scope`
is likewise only prospective engine redistribution, without selected-member
identity. No notice asset or registry entry is added from this check; adoption
remains disabled.

### Earlier partial installed-NDK captures (historical)

These exact reports predate the later 47-member capture summarized at the
beginning; their narrower artifact data remains useful but does not supersede it.

A later exact publication `3785c8518bedd38e205423534510ea5786925117816e5d461815c0d692b4ab0c` / SHA
`284349acc34b37f36fdb8195925834af8280a7e6` passed `Native engine probe / Android API 35 x86_64 CPU feasibility`
(run `42531164878`, job `128885450790`; status `vcs-read/a5a89d32cd964b59b484462893a6902e`). Its sanitized
`ndk-member-debug.json` (307,918 bytes; SHA-256
`da9c5bc35d49c4e4bb6c75c840dbf7ca591d0c92880fd28d94dc07f3e42ee5b4`; pages
`vcs-read/cd691e426cc04dfd84c06593fe86e93d` and
`vcs-read/03c9e8ad30bf44c7a64b6abeb8ccc43b`) binds the 26 selected
`libc++_static.a` members to archive SHA-256
`893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099` and link-map
SHA-256 `2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`;
all 26 have compile units and line tables, but the 1,506 file records contain
zero MD5 checksums. The bounded records establish these two member-to-path
clues, not source-byte identity:

| Selected archive member | Member SHA-256 / size | DWARF compile-unit path | Exact record |
| --- | --- | --- | --- |
| `libc++_static.a` / `algorithm.cpp.o` | `de7313505863e9cbb874b047a1dccfcf07c5e69a7c7e64c7fd9c6aeb6e472d72` / 1,280,352 bytes | `libcxx/src/algorithm.cpp` (component-relative) | `vcs-read/cd691e426cc04dfd84c06593fe86e93d`, `vcs-read/03c9e8ad30bf44c7a64b6abeb8ccc43b` |
| `libc++abi.a` / `cxa_demangle.cpp.o` | `8807afd3edd4b1dd569cefe42bfc7596060fdd7313a46003632db2d62a492930` / 2,158,776 bytes | `libcxxabi/src/cxa_demangle.cpp` (component-relative) | `vcs-read/79f110e6322c488d972aea21755815be`, `vcs-read/2d780a90e4af43ae87e91a074cf555d0` |

The `libc++abi` record is a separate 14,944-byte manifest (SHA-256
`a18c0ac4315ce69fcbb27ca9635579ae64a211e07aa28920d581f99ffd907daf`) for one
selected member of the 15 map-selected `libc++abi.a` members; its 69 line-table
files also have zero MD5 checksums. It binds that archive hash
`11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c` and the same
link map. The object SHA-256 values identify extracted binary members, not their
source text.

The distinct compiler-read summary (`android-compiler-summary.txt`, SHA-256
`98c689545204795200675800a6b1004aecc487ec55e25a4029ea8e17a18753ee`) reports
72 actual built objects, 72 compiled source keys and 1,435 selected inputs,
and explicitly limits this to compiler reads rather than surviving archive
members or legal approval. The complete 7,599-byte compiled-source manifest
(SHA-256 `399797e9bd52e0dd27c10c99fd64378f9a183f025f36cba0102e08ce507f05b3`;
pages `vcs-read/1b71064be25b4e98838452af83c04070` and
`vcs-read/39d3af58fcf44a01a4de9660ef0dcefa`) lists the probe's generated and
`source/...` files, not sources for the NDK's prebuilt runtime archives. Thus the
current compiler-read hashes cannot close source bytes for those archives.
Neither DWARF paths nor archive/member hashes prove source identity, patch
application, notice applicability or redistribution. The emulator probe is
API 35 x86_64 only, not physical-device evidence.

The earlier bounded capture completed on the exact diagnostic publication
`20ab85fc177a5dfa821f148cda27dac71473b5e51b486c4e87f9b887f67d9785` / SHA
`59cdc16f38ab3d18cf5a91aeff383b168e7792c4`, before its later DWARF and emulator
failures. Its manifest (`ndk-terms/manifest.json`, 2,735 bytes, SHA-256
`6a92040adc41f19068e0e621c0e0b17ff00f6d55d77423312cb7edc61740bff8`;
`vcs-read/4995c5cc44c24fbea2e2f794343675c5`) records 10 files totaling
1,988,532 bytes under its 64-file/16-MiB limits. Its declared capture scope is
package metadata plus matching root-level and host LLVM-toolchain license/notice/
copying/copyright files, not a complete package inventory or legal classification.
`source.properties` identifies
NDK 28.2.13676358 / r28c (108 bytes, SHA-256
`c00aa236fdb205e9be9edd9e2169763e48aca52735efff4e16f34205d49783b5`;
`vcs-read/52917ab1d9064711bb26316fb4d73726`). `package.xml` records the same
package revision and `uses-license ref="android-sdk-license"` (18,351 bytes,
whole-file SHA-256 `1d901b6452ef3f759a7d7a09b0c3ea5d745a60a8ae9a5be06db24b893ebf8a9a`;
exact captured artifact `vcs-read/e71cf72fea54473c81e5ed9c0fea84a2`; prior pages
`vcs-read/da7142b4dc9e411486fedcda2b3bc383` and
`vcs-read/47d58a05d9c84bd6ae47b91624f4fa80`). The embedded Android SDK
agreement says §§3.1–3.4 limit SDK use to Android-app development and restrict
copying or redistribution of the SDK except backup or where third-party
licenses require it; §3.5 says components licensed under open-source licenses
are governed solely by those licenses, and §3.8 prohibits removing proprietary
notices. This package-use condition is neither an open-source license for the
entire NDK nor a redistribution grant for the selected runtime archives. It
also does not determine which archive members qualify as open-source components
or which member-specific terms/notices apply; those still require exact
source/member/section mapping.
The manifest also identifies the following broad candidate notices; their
presence does not establish that every included notice applies to linked members:

| Installed NDK record | Bytes | SHA-256 |
| --- | ---: | --- |
| root `NOTICE` | 516,438 | `faf0dc52cf6ce9ab09a04b0c074a378dd2565ee1ed9bc1179d83793bcdba012e` |
| root `NOTICE.toolchain` | 799,639 | `789714a9076571c580cf531bdcebec776a4d889c12c3c1108adafc6e4338710a` |
| LLVM toolchain `NOTICE` | 130,424 | `f96f763beb66a7ba7a667647fc64c0226ace875e590c831fdd9579ec1c1d91e1` |
| LLVM toolchain `clang_source_info.md` | 11,370 | `8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454` |
| LLVM sysroot `NOTICE` | 494,921 | `2905ac5c59628352af990c748a8f4c3675a04f36eca7914612e3068661d2c6a6` |

The manifest additionally hashes the NDK toolchain's Python, pip and setuptools
license files. The inspected start of `NOTICE.toolchain` contains GPL-2.0 text;
the inspected sysroot notice contains multiple distinct attribution/license
texts. These broad installed-package records are not a license classification of
the map-selected static archives. The exact archive manifest
`validated-linker-map/llama-simple.map.archives.json` (`vcs-read/a0174cd30958445f915a379412d958c5`,
SHA-256 `77989f7a3172bedbd86b23a6f7fa2f5ab4dccef696ebe2657cf1dcad13df09fd`)
identifies four NDK runtime archives and 47 selected members: compiler-rt
builtins (one `emutls.c.o`), libunwind (5), libc++ (26), and libc++abi
(15). This bounds the selected archive-member set. The full source-info
patch-path comparison appears below, but it does not map member bytes to source
files or surviving sections. The required notice subset
and applicable terms remain unresolved until each selected member and
affected patch/section is mapped to its source, terms and distribution
obligation.

The corrected parser snapshot is publication
`3dc2ba80dd8f8b01bea7c80f5abf113668f9a751f9184359d0ef1e118c908d5b` / SHA
`bd2d8a0619fdbd1a5431e6671b81abc073d0b2c5`. Receipt-bound status shows
`CI / Design contracts` and `Native engine probe / Android API 35 x86_64 CPU
feasibility` passed (jobs `128737632108` and `128736947860`; evidence
`vcs-read/dc36aec496be4d5886c8b1f83d5f2d53`). Its
`validated-linker-map/llama-simple.map.contributions.json` artifact (first and
last pages `vcs-read/cc88d73fc051462e821406e220c6e6d5`,
`vcs-read/3b370cf9b1fd4d91808865f691f81541`) is 459,104 bytes with SHA-256
`504654291e47812ef7883f7f124879e921382fcd9ed4e0a4d08f88be3aefb6b5`; it records
1,563 input-section contributions across all 26 selected `libc++_static.a`
members. Each row records map line, member, input/output section, VMA/LMA, size
and alignment. Its archive identity is
`toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/x86_64-linux-android/libc++_static.a`,
SHA-256 `893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`,
size 14,336,094 bytes; the map identity is SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`, size
4,660,773 bytes. Those identities agree with the separately recorded archive
and map sidecars (`vcs-read/68517223cb504e98b12b70f95313ec4e`,
`vcs-read/dc743bbf69f04438a8ed1bcd528787a4`). The manifest contains debug
sections and is not evidence of retained executable code, exact source identity,
patch application, applicable terms or redistribution authorization; the raw
map has not been independently reassembled or rehashed here. No raw archive-member
objects are retained.

The compiler log reports Android clang 19.0.1, based on r530567e, repository
commit `97a699bf4812a18fb657c2779f5296a4ab2694d2` (`vcs-read/c2129f0d0cae49969429c6c18adadfde`). An exact upstream commit-metadata read identifies this as “Merge 3b5e7c83… for LLVM update to 530567”, with `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` as its second parent. The installed `clang_source_info.md` instead names that `3b5e7c83…` commit as its base revision and lists Android toolchain patches from repository revision `e727bfb014bd436f581a66a450c939a6983a1fc3`. The component `LICENSE.TXT` hashes recorded above were re-fetched at base revision `3b5e7c83…` and match, but this verifies only identical license-text bytes, not that the patched installed archives' selected object code matches the mapped source files. Patch-to-member/source closure remains open.

Official NDK issue #1894 asked whether `clang_source_info.md` covered only
Clang or all bundled LLVM components, explicitly including libc++; NDK
contributors answered “Yes” and clarified it was “the whole toolchain.” A
collaborator pointed to the `llvm_android` instructions for checking out a
prebuilt release and applying `toolchain/llvm_android/patches/PATCHES.json`
with `patch_manager.py` (issue capture `mizu_fetch/e579f70a79e7d4ca3dd04c83fcb52850138cfbb5ad56184dd1cb86579530c985`,
page SHA-256 `7fbaa4abdc6357d43c074d5fa8e21677f54860edae15e5ceb1b14c2ad65258d0`).
This corroborates the intended whole-toolchain scope of the source-info metadata
and supplies an official source-reconstruction route for libc++/libc++abi. The
issue concerns r26 canary (2023), not this r28c x86_64 installation; neither it
nor the reconstruction instructions attest that installed archive-member bytes
match reconstructed sources, prove a listed patch changed a selected member, or
resolve selected-section license/notice applicability.

### Pinned Android LLVM patches and selected inputs

The exact diagnostic Android publication is
`20ab85fc177a5dfa821f148cda27dac71473b5e51b486c4e87f9b887f67d9785` / SHA
`59cdc16f38ab3d18cf5a91aeff383b168e7792c4`. Its `Native engine probe / Android
API 35 x86_64 CPU feasibility` check failed (run `42458440551`, job
`128662333478`; status `vcs-read/df036fc3ae304d19b45d1b1810950baf`). The bounded
member-debug record says `llvm-readelf` returned exit status 1 scanning
`algorithm.cpp.o` and marks capture incomplete (`vcs-read/00f0b54c2f3845aca111ba414ee4c5bb`).
The same run's log records ADB seeing no device and then an offline device; the
emulator log includes a boot-completed message, but no ADB-online state or
successful smoke is recorded before the owned emulator process is killed during
cleanup (`vcs-read/f5630f03e54f46b284789fb6af741310`). Therefore source capture
and emulator smoke remain incomplete; this is not evidence of physical-device
behavior. Package and patch metadata captures completed. Its
`ndk-terms/manifest.json` (exact artifact `vcs-read/4995c5cc44c24fbea2e2f794343675c5`)
records NDK `28.2.13676358`, `clang_source_info.md` SHA-256
`8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`, and the
candidate notice files. The exact source-info bytes were read in the earlier
same-r28c probe (`vcs-read/5a60708a01b74460876c8a8e9ec0ecb9`,
`vcs-read/af0cdd28285b41128da2817ec8144328`); they pin LLVM base
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` and Android toolchain source commit
`e727bfb014bd436f581a66a450c939a6983a1fc3`. The same-r28c probe's `compiler.log`
reports LLVM-project revision `97a699bf4812a18fb657c2779f5296a4ab2694d2`
(`vcs-read/282338e9792e4c7c9aab2cac0afde1bf`). Gitiles metadata for that exact
Android `toolchain/llvm-project` commit lists
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` as its second parent (along with
first parent `d8003a456d14a3deb8054cdaa529ffbf02d9b262`) and describes a merge
for LLVM update 530567
(`fetch/8f681f457b8f4d193fae4939e74314310bcbdb648f32cce753e927e90ca2d0af`).
Thus the banner revision and source-info base are ancestry-related, not
conflicting revision claims. This commit graph alone does not prove patch
application to installed files or identify selected archive-member source bytes. The current patch metadata
is the 1,526-byte exact-SHA artifact `vcs-read/36db48b5025e49c68da696c62b80e289`
(SHA-256 `d8dc351b4d2a681fa16997a47c02b01f3921970c62146aa3c776b1dd048ef0b1`).

The exact CI capture contains metadata for these four patch blobs; decoded
payload identities and effect review are independently reproducible from the
immutable `llvm_android` commit:

| Patch path at pinned commit | Git blob ID | Bytes | SHA-256 | Bounded observed effect |
| --- | --- | ---: | --- | --- |
| `patches/move-cxa-demangle-into-libcxxdemangle.patch` | `21533ee8f77a251f9143f16c9043f8a68e419dae` | 3,857 | `6a8879953b2133491d4bc6be97332d4d031b837e0175227969f4ef7f7d6ef8b9` | `libc++abi` CMake build-graph change only; the exact map still names `cxa_demangle.cpp.o` inside `libc++abi.a`, with no separate demangle archive in that map. This does not establish the build option value or object-section provenance. |
| `patches/cherry/9a2fd97d391caf1060e303f636d7113501788d2f-r530567.patch` | `06f046b19b45d11a32a68b0ae33cfc0d9ba823e3` | 174,905 | `9b0a015f44a91d6ed83eb9ba4b0303f0e634daa8874199eb76d74f7d61dba7b3` | HWASan compiler-pass and test changes; compiler tooling, not a linked product-runtime archive. |
| `patches/cherry/b433076fcbacba8a3b91446390bbea5843322bcd-v2.patch` | `b9772a9cf10a19f1ad7c86db4a86ae73c2ed8a66` | 18,250 | `2f6b8beec77bfb2bff02b6cf341ff31ec424834aa28c23f30ce18bb12945d8eb` | Clang CodeGen and test changes; compiler tooling, not a linked product-runtime archive. |
| `patches/cherry/e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562.patch` | `cdd63954108d97d7c34018ccc9840cb8a6c703e9` | 15,251 | `4ff1cd2a122ecafc3d8920386bc3387b22c9b01e541931f9096b0f3d1047849d` | `libc++` regex iterator fix and tests; selected header/object provenance remains unresolved. |

The exact diagnostic publication's patch-source metadata manifest is
`vcs-read/36db48b5025e49c68da696c62b80e289` (1,526-byte manifest, SHA-256
`d8dc351b4d2a681fa16997a47c02b01f3921970c62146aa3c776b1dd048ef0b1`, describing
212,263 patch bytes plus a 16,039-byte tree index; 228,302 total collected bytes). The manifest
scope is hashes, sizes and Git object IDs only; the raw patch blobs are not
retained in CI. The checked-out temporary Git fetch has a 120-second deadline,
but the pack has no independent hard byte cap.

#### Official r28c prebuilt/build-record cross-check

The fetched AOSP platform manifest at `refs/tags/ndk-r28c` lists
`platform/ndk`, `platform/prebuilts/clang/host/linux-x86`, and
`platform/prebuilts/ndk` at that release tag (`mizu_fetch/1446e06620cf3a41e426ac3129c126185c6512364cf40480a84ef51a74757775`, SHA-256
`3ba7d35acb7c1f1cdec2e083e076c17034a914ad1484ed8ad3ca3c937ca681fd`). The
host-prebuilt tag tree (`mizu_fetch/d94361421e012c1611ed71be2e50b46bddb20981a375964231c2c1ee09fed4f7`)
contains `clang-r530567e`; its x86_64 libc++ tree identifies
`libc++_static.a` as Git blob `b5416bc9c2e386d7f0c4561d8cca99d397cda14f`
and `libc++abi.a` as `dab6da029cdfac8c822954bd4be98e3dfcbcb896`
(`mizu_fetch/487907202cd89381e4036cfd8f7dfcff27ed6698143f829ce7b55b0ae4123ba4`).

The same pinned `clang-r530567e` prebuilt tree's `BUILD_INFO` reports build ID
`13624864`, branch `aosp-llvm-r530567`, and source revisions
`llvm-project` `97a699bf4812a18fb657c2779f5296a4ab2694d2` and
`llvm_android` `e727bfb014bd436f581a66a450c939a6983a1fc3`
(`mizu_fetch/0919e9fc782b5175146b229c93857c267f7a16732c4f7cc9e5b60d8446ebea91`,
`experiments/08e7927e61a34cc0a296ee99588e87aa`). The NDK package's exact
`clang_source_info.md` bytes (11,370 bytes, SHA-256
`8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`) match
the file in that AOSP prebuilt tree (`mizu_fetch/7141d9bde0ac493e82d893d2f7cc0f567baf9fd5d1a1355483b9433c895d31db`,
`experiments/f85fc5aaddfb4685a7bb4cf35880b24d`). Its 130,424-byte `NOTICE`
also matches the NDK package's LLVM toolchain `NOTICE` SHA-256
`f96f763beb66a7ba7a667647fc64c0226ace875e590c831fdd9579ec1c1d91e1`
(`mizu_fetch/a46756cdc7b3a72c441c0d02cbca32a83e07f77d495464888725a3955adf13cd`,
`experiments/7b509b84264e4a9f9ff86a34554d5f88`; package manifest
`vcs-read/4995c5cc44c24fbea2e2f794343675c5`). This is byte-backed evidence
that the release package includes the matching prebuilt source-info and
artifact-level NOTICE; it does not assign an applicable notice subset to each
selected object.

The bounded `BUILD_INFO` key scan found no SHA/digest/artifact/output fields
(`experiments/dffa1a5d772844cfacbc96e64af32086`). The Git blob IDs name files
in the AOSP prebuilt tree but are not a byte-level comparison to the NDK
package's raw archive SHA-256. Thus the build/source metadata and notice
cross-check strengthen the common prebuilt-tree link, but do not prove the
47 selected archive-member bytes, their source/postimage identities, or
member-level notice applicability. Keep Android adoption disabled.

The four-entry capture allowlist and metadata-only manifest remain incomplete
as payload retention; the full installed source-info inventory has now been
intersected with the exact archive-member and compiler-read manifests. The
retained `clang_source_info.md` is 11,370 bytes with SHA-256
`8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`
(`vcs-read/b16654cc3bf946759bffa59d44c7396c`, continuation
`vcs-read/09c32684b9ff4a219be8f310a9d6d7b1`); it names LLVM base
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` and Android toolchain source
commit `e727bfb014bd436f581a66a450c939a6983a1fc3`. Its 52 patch entries were
decoded and their diff paths compared with all 47 map-selected NDK archive
member names (and basename-inferred source candidates) and the exact selected
compiler-input hash list. Four patch entries directly name a selected
compiler-read header; none directly names one of the candidate source paths
inferred from the 47 archive members. The other 48 entries modify
compiler/driver/linker code, build configuration, tests, nonselected
sanitizer/HWASan/OpenMP paths or other target architectures. These are direct
path results only: toolchain changes may affect generated code, and no path
comparison proves patch application, object-section survival or license
applicability. Paths in the table's selected-input column are relative to
`ndk/toolchains/llvm/prebuilt/linux-x86_64`. The four exact intersections are:

| Source-info patch | Exact diff path | Exact selected compiler input | Link-map relation and remaining limit |
| --- | --- | --- | --- |
| `f886dfed3ae6cf70827cedc8d8aefde6250a239b.patch` (`experiments/15418f8ce0bb4431ad2c5081095d8142`) | `libcxx/include/__config` | `sysroot/usr/include/c++/v1/__config`, SHA-256 `4a2eb47672b4f8c68000044174ba4ea01a00e287483a3fda12b29ed268fa93da` (`vcs-read/c55baa2e6768434ea8cf0fb8494de267`) | Header input; no direct member-source path. Upstream patch-commit hash does not match the installed input hash; presence and binary effect are unproven. |
| `e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562.patch` (`experiments/52e149171bb14295972aaff3b7922196`) | `libcxx/include/regex` | `sysroot/usr/include/c++/v1/regex`, SHA-256 `2ea7d95853a15ef16925668750ccdface9deead18c79fb3e8064447ff326d982` (`vcs-read/e4719ea39a8c4086b6b1df600ae8d707`) | The exact pinned patch section applied to the compiler-reported candidate reproduces this installed header byte-for-byte; the source-info record reports successful toolchain source-tree application. Header-postimage identity is established, but selected `regex.cpp.o` source bytes and surviving-object effect remain unproved. |
| `Revert-Fix-diagnostic-for-stdatomic.h-before-C++23.patch` (`experiments/fdd2d7dbe3f5413f959b130736580eae`) | `libcxx/include/atomic` | `sysroot/usr/include/c++/v1/atomic`, SHA-256 `99cb8c4b0cc7866a710f877a377c9749a3e3c6905d8eb7012b00859f20a4a1bd` (`vcs-read/800cb3aec4ed416da5af9ccce09ea7e4`) | Selected header input; the map has no `atomic.cpp.o` member. Header use/inline code and any emitted-section effect are not proven. |
| `patches/cherry/7d20ea9d32954e8e5becab8495fa509a3f67b710.patch` (`experiments/b8af38156bb743bea1d01296e5ed72e5`; exact decoded-source receipt `mizu_fetch/d6ca16e583f81fbd55a5654f5036bdbffee22622c753abbd669ef73a6255960d`; patch SHA-256 `06959acf502eaa68656e8c5a858111ef0abf3a3efef086a203cd607a43a297a1` in `experiments/6255320b27ec481b861405620a9d3e0f`) | `clang/lib/Headers/limits.h` | `lib/clang/19/include/limits.h`, SHA-256 `201a7790932ddd1da2b69c0484d6d8ecd076e08684aabc5ce984bd0fa8ef2cf8` (`vcs-read/4b378905b66c401698249f915c141d39`) | The pinned upstream patch adds `__BIONIC__` to the visibility guard for `LONG_LONG_MIN`/`LONG_LONG_MAX` and adds an explicit arm64-linux syntax test. This is only the candidate patch effect: installed-header bytes were not compared to the patched source and no application, emitted-code effect, notice applicability or redistribution conclusion is established. |

The complete two-page artifact inventory for this publication
(`vcs-read/d6a5d402b76f4afa93e824c6df38515f`, continuation
`vcs-read/91af38e63bf749a590cc96db8cac8bcd`) retains the archive manifest,
link map, compiler-input hashes and notice records, but no raw NDK runtime
archives or extracted archive-member objects. Exact source/member provenance
therefore cannot be recovered from these retained CI artifacts.

Representative non-overlap checks include compiler-rt sanitizer-common code
and tests (`experiments/8f0c09ce7db342b0ab38a6d182a83f83`), the AArch64
`sme-abi-init.c` builtins path (`experiments/cf1ad34f6f854620ba3889f24bc8d1eb`),
HWASan-only paths (`experiments/f597dd462c6747a98345d206d05e3698`,
`experiments/4c7282f3061945fab7783dcf7fdd0e55`), and `nl_types`-related OpenMP
runtime code (`experiments/8d1dcff7ab4a4bc1a0c486a3c54afb13`). These examples
do not substitute for the full path comparison or establish whether toolchain
changes influence emitted code.

The source-info inventory closes only this bounded diff-path intersection. It
does not close exact archive-member source identities or surviving sections,
postimages for other selected inputs, member-level patch state, per-file notice
obligations, or user-facing notice delivery. The regex header is an established
postimage match, but no selected archive member is bound to it. The app has a user-accessible Flutter license page: the info
button in `lib/main.dart` opens it, and `test/licenses_test.dart` verifies
bundled notice access. The current app registers only the Unicode and crypto
notices from `assets/licenses/`; `pubspec.yaml` packages those two assets and
no NDK notice payload. This is a delivery surface, not delivery of the NDK
notices. The broad `NOTICE.toolchain` contains GPL-2.0 text, but these path
comparisons establish neither applicability nor irrelevance. Keep all unknown
selected terms fail-closed and engine adoption disabled.

The demangler patch affects build-graph selection. A bounded decode of the
exact `9a2fd97` patch in experiment
`experiments/2aa9e6e756234995819851b9e7b6ce5b` measured 174,905 bytes and
SHA-256 `9b0a015f44a91d6ed83eb9ba4b0303f0e634daa8874199eb76d74f7d61dba7b3`,
matching the NDK manifest; its six diff paths are the HWASan
instrumentation pass and five tests. None names the candidate
`compiler-rt/lib/builtins/emutls.c` path for selected member `emutls.c.o`
(`vcs-read/a0174cd30958445f915a379412d958c5`). This rules out a direct edit
to that candidate source path by this patch only; member-source identity and
surviving-section provenance remain open. The complete diff-path intersection
is recorded above. The CodeGen patch is a
compiler change. The regex patch's exact header-postimage identity to a selected libc++ input is
established, and the source-info record reports successful toolchain source-
tree application. Neither item links `regex.cpp.o` to those source/header bytes
or establishes survival in the linked runtime object.

The fourth captured patch raw payload was independently fetched from the exact
`llvm_android` revision `e727bfb014bd436f581a66a450c939a6983a1fc3` through
Gitiles (whose endpoint returns Base64) and decoded in bounded experiment
`experiments/52e149171bb14295972aaff3b7922196`: 15,251 bytes, SHA-256
`4ff1cd2a122ecafc3d8920386bc3387b22c9b01e541931f9096b0f3d1047849d`, matching
the NDK capture manifest SHA-256; that manifest records Git blob ID
`cdd63954108d97d7c34018ccc9840cb8a6c703e9` (`mizu_fetch` receipt
`95d67600306683e5838227da6c404ce6f374678d996c30e56148f72fefc266a3`). Its diff
names only `libcxx/include/regex` and two tests; it updates
`regex_iterator::operator++` to preserve the preceding match end as the
unmatched prefix after a zero-length match, and the added test declares
`Apache-2.0 WITH LLVM-exception`.

The exact compiler-input record selects this header, and the
link map selects `libc++_static.a(regex.cpp.o)`. The earlier exact r28c selected-input
artifact page (`vcs-read/2df5e51c0539440bb5e5d15ff2913609`) hashes the installed
`sysroot/usr/include/c++/v1/regex` input as
`2ea7d95853a15ef16925668750ccdface9deead18c79fb3e8064447ff326d982`. Exact
immutable-source fetches hash the header at pinned LLVM base
`3b5e7c83a6e226d5bd7ed2e9b67449b64812074c` as
`897795afd99ac6fea51498ab5bdcdfac55bfd652e82200e8a0fe8a3d9ea35451`
(`mizu_fetch` receipt `f614c261c435ba26dbc74edc5353061a4817a22b0ee0b9712111292cdf988cc1`)
and at upstream patch commit `e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562`
as `60ae1433a22fac00ed0935778d1f3fa7e33b37e99aa33e1907273fa02fdd685a`
(`mizu_fetch` receipt `193d5ec9a2c090a79f73ba0e285ee545a8a2211579bd22111dc42132b5191b75`).
All three byte hashes differ.

A fresh immutable-source check fetched `libcxx/include/regex` at compiler-
reported LLVM commit `97a699bf4812a18fb657c2779f5296a4ab2694d2`: its 212,825
bytes and SHA-256 `897795afd99ac6fea51498ab5bdcdfac55bfd652e82200e8a0fe8a3d9ea35451`
are identical to the source-info base `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`,
but not to the upstream patch-commit header. Fresh exact source receipts are
`mizu_fetch/214989f9f14857abe317f1e6609c32ef739739c946684efad9bcee58eaf9599c`
(base), `mizu_fetch/ff762f9a255360c1140bd1acd8e2281d7d953e83d9ef6024f04bbd38c2448a51`
(compiler-reported commit), and
`mizu_fetch/5270406d11283568e964439fc2b4c9b89a7812db3bc747ec070bb56d151ae329`
(upstream patch commit). Bounded Git blob hashing gives the base/merge object
`dc3db93744b489a32dc1abb0f63c63faf23aaed0` and patch-commit object
`46968357d39747d887c2e105dd579487ff84d864` (experiments
`e3334137e11b4ed78ccf3805f06246e7`, `d2c1106bb6de43ff8aacfe36099c3b1f`,
`12c07ee7f03949f399e7507951fbb664`). The latter matches the upstream commit
diff's postimage prefix `46968357d397`
(`mizu_fetch/ec7748ca84bf492028ca84db48a8810d99ef00fc3be3e3551e87efe1f655db4a`).
That hunk adds `regex_iterator` friendship and updates prefix bookkeeping after
successful search, preserving the previous match end for zero-length matches.
The exact pinned patch section applied to the compiler-reported candidate
produces the installed input byte-for-byte (see the postimage comparison above),
so the header is an exact candidate postimage despite its distinct hash from
either unmodified source revision.

The selected-input record establishes that the header is a compiler input, and
the link map selects `libc++_static.a(regex.cpp.o)`. Neither links that object
to the header's bytes or proves that the patch's changed code survives in the
object or final executable. Header identity is established; member-to-source
and patch-to-binary provenance remain unresolved. The changed source/header files carry Apache-2.0 WITH
LLVM-exception SPDX identifiers; component-level legacy alternatives and the
license choice for any selected binary section remain as described above.

The exact c87 publication captures all four patch paths as metadata only; its
`patch-source-capture.log` records four files and 228,302 total bytes
(`vcs-read/d9758c2d11614dcf8009cb751a57f825`). The raw patch blobs are not
retained, and this confirms capture execution—not patch-to-installed-header
identity or surviving binary code.

LLVM `LICENSE.TXT` at pinned base `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`
has whole-file SHA-256
`8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee` and was
read in full (`mizu_fetch` receipt
`d1d1fded9c6e52c13b7929cb38acd367f76f773c57f6b0bd6e4e422e3d18c42d`). It
contains Apache-2.0 plus LLVM exception text, a third-party license notice and
legacy UIUC/NCSA terms. File headers at that immutable base revision identify
`clang/lib/CodeGen/CGDecl.cpp`,
`llvm/lib/Transforms/Instrumentation/HWAddressSanitizer.cpp`, and
`libcxx/include/regex` as `Apache-2.0 WITH LLVM-exception`; the changed
`libcxxabi` CMake files have no overriding file header observed. This classifies
these reviewed LLVM patch/source files only. It does not classify every NDK
archive member or notice: the installed broad NDK `NOTICE` and `NOTICE.toolchain`
include other attributions, and their applicability must be mapped to exact
selected member/source/section before distribution.

The source-file spot checks used the exact base-revision raw-source receipts:
`CGDecl.cpp` (`vcs-read/5b08d3658d04a28fa7e7ec4fdc18e865e4bc9dabd6dad482425baa1753e258b6`),
`HWAddressSanitizer.cpp` (`vcs-read/919e5a18b4d76b7492d2c637a03e19b9551d9f59dd43564504f261c88c6213c5`),
libc++ `regex` (`vcs-read/267def09866ca3ba1122834000e5f7e06ed8ab0efa9a7220efbf5c52cc9967ab`),
and `libc++abi` CMake sources (`vcs-read/67d6bd8cf494fa69223a8d14e77cfadfbdf21a4d03cd04ae78749bd3486c5c8d`,
`vcs-read/9a90d75b69bb91f364a6dbabdd545516775663a2c52c9731b3d0c43e67304b4f`).
The exact file terms/payload hashes do not authorize product adoption. The NDK
static-runtime member-to-object/source/section mapping, complete applicable
notices, user-accessible notice delivery, OS runtime terms, ARM coverage and
physical-device evidence remain open. No distribution or support claim is made.

## Pinned inputs and review

`tools/engine_probe/fixtures.json` pins llama.cpp b12183, commit
`31424b7cf14604ca65a9195123da1413f31c4472`, and its 39,104,147-byte source archive,
SHA-256 `541aeea240dbceb48de352122b30a26ac32ec5fd936c62442037bf04310a0270`.
CMake verifies it before extraction. The acquired archive is available for local
read-only inspection; no local C++ build or inference is claimed.

`tools/engine_probe/model/fixtures.json` owns the exact model pins, all separately
acquired from `Qwen/Qwen2.5-0.5B-Instruct-GGUF`, immutable revision
`9217f5db79a29953eb74d5343926648285ec7e67`:

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `qwen2.5-0.5b-instruct-q4_k_m.gguf` | 491400032 | `74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db` |
| `LICENSE` | 11343 | `832dd9e00a68dd83b3c3fb9f5588dad7dcf337a0db50f7d9483f310cd292e92e` |
| `README.md` | 4856 | `fa1fede7f775a20f111cc098c00900092020572ce78976970a5b0ad9ca211999` |

All three were independently hash/size-checked and passed local in-place probe
validation, including the model's GGUF v3 header. The complete LICENSE is
Apache-2.0, copyright 2024 Alibaba Cloud, without added restrictions: permissive
copyright/patent grants, redistribution/license/notice obligations, no trademark
grant or warranty. This authorizes the separate unmodified developer experiment,
not model bundling. The card's multilingual/0.49B description is upstream
information, not measured quality or language coverage.

`tools/engine_probe/model/plamo_fixtures.json` separately pins the operator-chosen
PLaMo 3 Translate 0.8B artifact from `pfnet/plamo-3-translate-0.8b-GGUF`, immutable
revision `437115d67f543bcf630eac1cdc0735f8cdee4b2e`:

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `plamo-3-translate-0.8b-Q4_K_M.gguf` | 573126848 | `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6` |
| `LICENSE/en` | 14585 | `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` |
| `LICENSE/ja` | 15669 | `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a` |

`LICENSE/en` and `LICENSE/ja` are the PLaMo Community License; the developer run
accepts the English text's exact SHA-256 on each run. The operator's licence
determinations are in `design/translation_route_audit.md`; this is developer
testing of a separately acquired model, not product bundling.

## Shared smoke and Windows invocation

On Windows x64 with CMake, MSVC, Python and the digest-named reviewed fixtures:

```powershell
cmake -S tools/engine_probe -B build/engine-probe -A x64
cmake --build build/engine-probe --config Release --target llama-simple --parallel 2
python tools/engine_probe/smoke.py --executable build/engine-probe/bin/Release/llama-simple.exe --timeout-seconds 180 --output-bytes 8192 --fixture-dir C:/reviewed-fixtures --accept-terms-sha256 832dd9e00a68dd83b3c3fb9f5588dad7dcf337a0db50f7d9483f310cd292e92e --tokens 16
```

`smoke.py` never downloads or discovers models. It reads the complete terms
first and requires their exact SHA-256 as explicit acceptance **on each run**,
then streams/verifies the card and weights. Missing/nonregular/link/reparse paths,
size/hash mismatches and invalid 24-byte GGUF v3 headers fail before engine use.
Inputs are read-only, without cache copies or remembered consent. These path
checks are not a race-free product broker: the executable reopens the path, so
fixtures must remain under developer/isolated-runner control.

Missing and truncated GGUFs must be rejected by the actual upstream executable
with exit 1 and the model-load diagnostic on stderr; crashes/timeouts do not pass.
Without `--fixture-dir`, the script explicitly reports that inference was not run.
With fixtures, a fixed public ChatML prompt requests the French translation of
`Hello.` using CPU `-ngl 0`. Exit 0, nonzero decoded-token diagnostics, an exact
prompt echo and generated-only `Bonjour` are required. Stdout/stderr are separate;
CRLF is normalized, and truncated stdout/unexpected echoes fail. Prompt or stderr
matches cannot pass. This is one synthetic smoke expectation, not a quality,
performance, language-coverage or privacy evaluation.

The PLaMo stage is the Linux x64 job `linux-plamo-smoke`; it is host developer
evidence only, with no product platform or device claim:

```bash
python tools/engine_probe/plamo_acquire.py --directory /tmp/plamo --accept-terms-sha256 0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7 --timeout-seconds 300
python tools/engine_probe/plamo_smoke.py --executable build/engine-probe/bin/llama-simple --fixture-dir /tmp/plamo --accept-terms-sha256 0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7 --tokens 16 --timeout-seconds 300 --output-bytes 8192
```

`plamo_acquire.py` verifies the terms before it fetches the weights.
`plamo_smoke.py` sends the PFML3 prompts Kotoha builds for `Hello, world.`
(en→ja) and `こんにちは、世界。` (ja→en) and requires exit 0, a positive
decoded-token diagnostic per run and a non-empty answer in the target's script
(Japanese or Latin); an exact prompt echo, with or without the tokenizer-added
BOS, is stripped, any other surviving control token is an echo and fails, and
the exact wording is not a gate. On Linux it also prints
the peak child RSS from `getrusage`, the loaded engine's measured memory. This is a
load-and-generate check at the pin, not a quality, speed or language-coverage
evaluation.

## CI and resource policy

`Native engine probe` runs on path-scoped `mizu` pushes or manual dispatch,
independently of Flutter. Common/tools/server/UI/network helpers, dynamic
backends, native ISA detection, AVX-family/FMA/F16C/SSE4.2/BMI2, accelerators,
OpenMP/BLAS and optional CPU providers are disabled. Actual generated inputs,
not cache booleans alone, determine the selected closure below.

`acquire.py` is explicit CI/developer tooling, never a product download path.
It acquires/verifies the complete pinned LICENSE and checks that invocation's
acceptance **before downloading, hashing or reading any weights**. Both native
runners recheck complete terms, card and model before engine use; consent is not
remembered. Fixtures live outside artifact globs, never in an APK or product.
Windows `always()` cleanup and the Android owner trap remove them; runner loss
or job cancellation ultimately relies on disposable runner teardown.

Windows defaults remain two build workers, 300 seconds/network I/O, 180 seconds/
call, 16 tokens, 8192 bytes per stdout/stderr tail, a 10-minute acquisition-step
deadline (step `timeout-minutes`) and a 15-minute job deadline. `ENGINE_DOWNLOAD_TIMEOUT_SECONDS`
remains per-I/O; the step deadline bounds the whole acquisition.
Android has the explicit configuration below. Engine memory and internal build
and spool disk use are not hard capped. Hosted native steps report fixed stage
and exit-status diagnostics instead of replaying tool output or runtime tails.
Artifacts use allowlists even on failure; any partial summaries do not imply
capture or inference passed. Current uploads exclude raw maps, configure/build/
runtime logs, Ninja logs, and MSBuild read-tracking text; earlier hosted artifacts
remain until their existing repository retention expires. Neither weights nor
executables are retained. Unit tests use synthetic files/transport/processes only.

The Windows artifact contains the executable digest, selected compiler-read
manifests and summary, the SIMD witness, sanitized loader-provider JSON and
summary, and the generated `llama-version.h` and `ggml-version.h` headers. CMake
inputs and MSBuild tracking text stay runner-local for the capture scripts.
Dumpbin output stays internal until runtime-provider capture finishes; that step
removes it even on failure.

## Android hosted-emulator invocation and evidence

The `android-cpu` job in `.github/workflows/engine-probe.yml` runs
`bash tools/engine_probe/android_ci.sh`. It reuses the app CI profile
`system-images;android-35;default;x86_64`, `pixel_2`, hardware acceleration and
headless/no-snapshot boot; it does not run or alter app instrumentation.
Pinned Flutter **3.47.9**, revision
`c197ca5199e9ee5661e865596c9c07294dfab51c`, declares NDK **28.2.13676358** in
`packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt`. The script
checks that source default and cached version JSON without invoking Flutter CLI.
CMake uses that NDK's Android toolchain, API 35, `x86_64`, `c++_static`, Release
and Ninja. Engine libraries are static; Android system runtime libraries are not.
No extra engine, model, accelerator or third-party Python dependency is selected.

All settings below are required environment variables (workflow values are
documented defaults, not product limits); empty/invalid settings fail closed.
Changing the reviewed target/toolchain requires updating the explicit selection
checks, not silently falling back to a host compiler or latest NDK.

| Workflow configuration | Default / meaning |
| --- | --- |
| `ENGINE_NDK_VERSION`, `ENGINE_API`, `ENGINE_ABI`, `ENGINE_SYSTEM_IMAGE` | `28.2.13676358`, `35`, `x86_64`, `system-images;android-35;default;x86_64`; exact selected profile |
| `ENGINE_AVD_DEVICE`, `ENGINE_EMULATOR_PORT` | `pixel_2`, `5554`; port must be even, within emulator protocol range 5554–5682, and unused |
| `ENGINE_BUILD_ROOT`, `ENGINE_TEMP_ROOT` | `build/engine-probe-android` (must not exist), runner temp base; fresh exclusive temp child owns fixtures and AVD data |
| `ENGINE_DEVICE_ROOT` | `/data/local/tmp`; canonical, existing non-aliased directory, optionally beneath it with alphanumeric/underscore/hyphen components |
| `ENGINE_BUILD_JOBS` | `2`, positive integer |
| `ENGINE_BOOT_SECONDS`, `ENGINE_BOOT_POLL_SECONDS` | `180`, `2`, finite positive boot deadline/poll interval |
| `ENGINE_ADB_SECONDS`, `ENGINE_PROBE_SECONDS` | `30`, `180`, finite positive transport allowance / per-engine device deadline |
| `ENGINE_DOWNLOAD_SECONDS` | `300`, finite positive network-I/O and total Android acquisition deadline; no download retry |
| `ENGINE_OUTPUT_BYTES`, `ENGINE_TOKENS` | `8192` per stream tail, `16` generated-token budget, positive integers |
| `ENGINE_LINKER_MAP_MAX_BYTES` | `134217728` bytes (128 MiB); Android LLD map is validated whole or the probe fails, never truncated |
| `ENGINE_NDK_TERMS_MAX_FILES`, `ENGINE_NDK_TERMS_MAX_BYTES` | `64` records, `16777216` bytes (16 MiB); installed-package record capture fails rather than silently omit files |
| `ENGINE_NDK_PATCH_MAX_BYTES`, `ENGINE_NDK_PATCH_FETCH_SECONDS` | `16777216` bytes total for source-info, selected tree index and 51 patch blobs, with manifest bounded separately; transport bytes are not measured; `120` seconds total fetch/capture deadline |
| `ENGINE_ACCEPT_TERMS_SHA256` | Complete LICENSE digest above, explicit developer-test-only acceptance |
| `ANDROID_HOME`, `FLUTTER_ROOT` | Supplied SDK roots, required; no SDK installation is assumed locally |

The Android job deadline is 25 minutes. `android.py --help` documents the matching
explicit transport CLI: executable/fixture/ADB paths, serial, unique owned AVD
name, device root, acceptance, token, output, engine and ADB budgets are required.
It is **only** for an exclusively owned disposable emulator, never for attaching
to a user's device. The CI script creates a unique AVD name; transport verifies
that name, emulator property, API, ABI and nonempty build fingerprint. Every ADB
operation selects the exact serial. No PTY is allocated, preserving separate
stdout/stderr and remote exit codes; shell arguments use explicit POSIX quoting.

After consent, a unique exclusive device directory receives the real binary,
truncated GGUF and model. SHA-256 verifies every transfer, including binary and
malformed fixture. The shared smoke invokes both real loader rejections and the
same generated-only translation check, with no duplicate prompt/output logic.
Android toybox `timeout -s KILL` watches **the device process**, with the host ADB
timeout adding the transport allowance. Nonzero commands, timeouts, truncated
control evidence, missing diagnostics/providers/hashes and cleanup errors fail.
Device files are removed on success and failure. On any exit the outer CI trap
kills/waits for **only its own session/process group** (`setsid` plus negative-PID
kill) and deletes its exclusive AVD/fixture directory, even if ADB or remote
cleanup fails. The kill ends the wrapper and descendants retaining its group;
wait reaps the wrapper, and the host reaper collects orphaned children. Detached
helpers, untrappable cancellation and runner loss rely on disposable runner
teardown; no broad process-name kill or blind retry is used.

The Android-only `llama-simple` link writes `llama-simple.map.pending` in the
clean build root. `linker_map.py` requires a regular, nonempty file within
`ENGINE_LINKER_MAP_MAX_BYTES` (128 MiB default), parses and hashes it in one
bounded pass, resolves each `.a(member)` within the build or NDK root, and
hashes each unique regular archive. It stages the map and three JSON records
with one directory rename. The size/SHA-256 sidecar identifies the raw map; the
archive manifest lists root-relative paths, archive sizes and digests, and
selected members. The contribution manifest records every parsed build/NDK
archive-member row's input/output section, VMA/LMA, size, alignment and map line;
member names are identifiers, not object-byte hashes. The parser validates each
mapped contribution against its enclosing LLD output section, rejects malformed
headers and mismatched explicit labels, and serializes all mapped archives,
not only libc++ runtime rows. It makes no claim about unreferenced archive members.

The developer-only `linker-contribution-audit.json` (schema 2) checks agreement
of map and archive identities across bounded normalized records and checks
build archive paths against the `llama-simple` link inputs. It does not read
the raw map or archives. Alongside aggregate counts and the exact normalized
contribution file's size and SHA-256, `members` has one entry per manifest
member, sorted by archive `root`, safe root-relative archive `path`, and
`member` name, and repeats the validated archive `size` and `sha256` for an
exact archive-identity join. Each entry reports the total validated row count
(`contributions`), the count with nonzero size (`nonzero_contributions`), and
the sorted unique `output_sections` names from those nonzero rows only. The only
path is the safe relative archive identity; no source paths, map addresses,
line numbers, input-section names, or raw row content are included. This
establishes which named members and nonzero output sections are represented in
the validated link evidence for the probe; it does not prove extracted object
source-byte identity, patch
survival or behavior, full application runtime closure, notice applicability,
licensing, redistribution rights, or adoption.

The NDK member-debug captures still read the validated raw map. Android exit
cleanup removes the raw map (including pending or interrupted validation copies)
after its consumers and before upload; only the three JSON records staged with
it are eligible for upload.

The historical exact Android inventory in publication
`0f9b59bf92eca25d42bce26015e3254228419da6853def4fe4a7b360f32f19f0` / SHA
`678896ce4c8d9b73ba56d897e0d575e36e67ea7e` has a 5,417-byte archive manifest,
SHA-256 `6be9cfbb85dffc2f419d832fc03f280775a929b62fb0ee3d3cd36ebc48bc2474`
(`vcs-read/44542b47ba7e4958aaadf7c4cf3bcc39`), and a 96-byte map sidecar,
SHA-256 `4f1b583fec32579adb492d8cc7bc0769ef46b4fbcc3f1856ab78efbafe558ac3`
(`vcs-read/9a04acbf8a2e4257b107f388e9f344a5`). Both declare the 4,660,773-byte
map SHA-256 `2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`.
The manifest binds `libc++_static.a` (14,336,094 bytes, SHA-256
`893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`) to the
same map. The exact DWARF report is tied to this archive-manifest digest and
records 26/26 selected members with compile units
(`vcs-read/5701564fb46b4a78b51bb250a1f061f5`). The raw map, archive inventory
and DWARF metadata do not prove source identity, patch provenance, applicable
notices or redistribution rights. The contribution manifest is absent from
this publication.

The `android-api35-x86_64-engine-probe` artifact allowlists the map sidecar,
archive/contribution manifests, audit summary, selected `link-inputs.txt`,
generated `llama-version.h` and `ggml-version.h` headers, executable/tool
digests, selected compiler-read manifests and summary, the Android SIMD witness,
and bounded NDK source, terms and member-debug evidence. Raw build inputs such as
`compile_commands.json` and the Ninja dependency database remain internal.

`android-simd.json` is a compile-input witness, not a runtime or licensing
result. After the cross-build, the probe matches the exact `ggml-cpu` `ops.cpp`
entry in CMake's compile database, checks the pinned `ops.cpp` and `vec.h`
digests, and replays the entry's flags with the installed NDK Clang on a fixed,
header-free C++ macro witness. The report contains the ABI, API, normalized
compiler and target, source digests, a digest of the working directory and
argument vector, macro booleans and the selected `ggml_v_expf` branch. No raw
paths, commands, source or compiler output are retained. The compile-database
paths are canonicalized and accepted only when they resolve under the captured
build or NDK roots; parent components are allowed only within those roots. The
selected row must still match the pinned `ops.cpp`, expected `ggml-cpu` object,
and captured build working directory. Escaping, missing, ambiguous or
unsupported inputs stop the probe with the bounded wrapper
`failure-android_simd.json` plus `failure-android_simd-reason.json`. The latter
contains only fixed schema/version, stage, command id, an allowlisted reason
code, and false raw-retention flags; unknown exceptions collapse to a generic
code. Neither report contains compiler output, paths or command text, and
neither establishes a branch. Since the witness is header-free, the branch is
the pinned `vec.h` conditional outcome under the exact compile-group macros,
not proof that `ops.cpp` includes that header or that the function survives
linking; function retention and runtime integration remain unresolved.

The smoke validates the on-device
linker `--list` output, the corresponding system/APEX provider hashes, and the
runtime fingerprint without uploading or echoing raw runtime output. Pinned Android 15
[`linker_main.cpp`](https://raw.githubusercontent.com/aosp-mirror/platform_bionic/android-15.0.0_r1/linker/linker_main.cpp)
(sha256 `cf65df734b5e8235e6394e8556f74b2cd97ddec2779186a31ccdb6476be4688d`,
lines 807-810 set `g_is_ldd`, 489-492 exit before constructors) and
[`linker.cpp`](https://raw.githubusercontent.com/aosp-mirror/platform_bionic/android-15.0.0_r1/linker/linker.cpp)
(sha256 `d19c5ace78827e3c12b3238778beacb51fe789768251726df3b4cc56b04ae62b`,
lines 3336-3338 emit each non-main library as `\t<soname> => <realpath> (<base>)`)
define the record syntax. A strict parser requires nonempty output, unique
soname/path identities, canonical `/apex/` or `/system/` paths and no skipped
rows; every represented provider is accounted for and hashed, and
incomplete/unknown/malformed/truncated evidence fails. No mandatory library
names are inferred from link flags (a host `--as-needed -ldl -lm` build can
retain only `libc.so.6`, which warns against that inference without proving
Android closure). These are runtime loader resolution evidence, **not live
process mappings, all dlopen paths, static members or legal closure**.

`ninja_reads.py` matches valid Ninja dependency records for **actual built** compiler
objects to unique configured Clang commands, cross-checks compiled outputs in clean
Ninja v5 or v7 build logs (both use the validated five-field record shape), and
requires each compiled source in its own read set. Dependency records for non-object
link outputs are outside compiler-read scope; the linked executable's target query
is retained separately. Unmapped `.o`/`.obj` records still fail, and every compiled
output in the build log must have its own validated dependency record. Unknown log
versions remain rejected. Compiler records reject missing/empty/stale/malformed
entries, missing or non-file inputs, parent traversal, aliases escaping roots and
dependencies outside configured roots. Every raw compiler dependency is resolved and checked; the output
manifest deduplicates paths that resolve to the same canonical file. Most-specific
configured `source`, `generated`, `ndk`, `probe` roots produce sorted UTF-8/LF
SHA-256 manifests (`android-selected-sha256.txt`, `android-compiled-sha256.txt`)
and counts (`android-compiler-summary.txt`). POSIX case is preserved; Windows
tlogs and case folding are not reused. Configured but unbuilt targets are not
included in selected-read membership. The script still attempts independent
native smoke after a compiler-read capture failure, but returns failure for
incomplete capture, never inferred closure.

**Earlier full-feasibility evidence:** the exact Android API 35 x86_64 and
Windows x64 native probes passed in run `43574641819` on publication
`bc2b91c46c59e6aa402d10d236c8fdd87d2343d8e4051fc7f4a917ad25329e70` / SHA
`48a430f888442ed162987ac2b349ab5a4f59161b`
(`vcs-read/56e67b92ac5a4948b317a819eb855c4f`). The Android link-map artifact
names 47 NDK r28c archive members; the selected-member debug report has no file
checksums for 26 libc++ members, and the bounded terms/patch captures do not
establish member source bytes, patch application, or applicable notices
(`vcs-read/7d8df45d843b4c7599f8cac395dc375c`,
`vcs-read/12b7de0adf764aa4b400b59ae039941a`). Following the operator's reply
to question `c25999485d7b47c385c158c092eb5e5c`, no additional build-provenance
input is available; Android adoption remains disabled.

The Windows x64 source-read capture on publication
`877c08b7a0817c402ed2d56448330286b37cfe1b0f5cbcbce4582c847b8309d0` / SHA
`e3f995dfd0ce10bfd53dee28b7da7d4b1330d292` records 72 compiler source keys and
581 unique inputs: 61 source keys, 11 generated keys, 302 source-root inputs,
13 generated inputs and five MSVC read-tracking files
(`vcs-read/1e7fe4c4f1f649109c736f6e98805777`,
`vcs-read/1e3d1a3713d34f1cb16782f14f304d2a`). Its source manifest
`faf08d710aacca675ffbebd3470592a9ae0efda170d6b4657fcb62fad446eb2c` binds the
selected `ggml/src/ggml-cpu/ops.cpp` bytes to SHA-256
`071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73`; the exact
row appears on the verified first page of the retained `source-sha256.txt`
artifact (`vcs-read/017ffd3366244d028b5a89417656cf4e`, page SHA-256
`291fe8f06ed26403dd6e5c8cb21b4a9dffb622ba6e991d328712453e1ad232ba`). The
manifest row for `src/unicode-data.cpp` is SHA-256
`5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`
(`vcs-read/2daa9fe581554b2fac543c79d5899d4a`,
`vcs-read/6a887f95777946f682cbe4a452ff6265`). The later c938 run's verified first and final pages of
`source-sha256.txt`
(`vcs-read/a3810c0145454a12b3b0982b58da568f`, page SHA-256
`291fe8f06ed26403dd6e5c8cb21b4a9dffb622ba6e991d328712453e1ad232ba`;
`vcs-read/3299afeab31b4b78b41bc3d1bffd69ca`, page SHA-256
`fd499925e049986ce3af5a94845ca203f15412c67f4650e2146b3cd7f0a35896`) contain
the same `ops.cpp` and `vec.h` hashes plus the `src/unicode-data.cpp` hash.
The adapter reports whole-file digest
`faf08d710aacca675ffbebd3470592a9ae0efda170d6b4657fcb62fad446eb2c`, but the
middle pages were not read, so full-manifest identity was not independently
verified. These selected-file rows establish input-byte identity only, not
upstream revision or patch provenance; the reads are not binary-member
provenance or license closure. In `ops.cpp`, the selected YaRN rope function is
attributed “MIT licensed. Copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng”
and links to `jquesnelle/yarn`; the root `LICENSE` has a different copyright
line naming the ggml authors. The GitHub API path-history query for
`scaled_rope/LlamaYaRNScaledRotaryEmbedding.py`, bounded through the PR merge
time, lists one published root commit,
`a18e54988639030e706f6ff9db224cf74e08a65a` (2023-08-31, “publish YaRN”;
`mizu_fetch/f6027d063a2c11fd545b0037333a2b990a3e88b36ba28b176e6bb849c479b1cd`).
At that exact commit, GitHub identifies the 4,339-byte Python file as blob
`f4b82cb37b3584cb0f878ab453815e27e946925d` and the 1,088-byte `LICENSE` as
blob `bf8c87304a63657d159dabdf69d029d035c6b639`. Recomputing each Git blob ID
from the pinned raw response bytes matches the API object IDs; their SHA-256s
are respectively
`fa097066e5792239ff4375dd84ed65d6c01bce8a2b6f1083dd4504151210a4af` and
`c3ec00ded224ebaaa673373961babc2d79f3081914897f3325cb7927a76234c1`. The
selected engine `ops.cpp` was also fetched at commit
`31424b7cf14604ca65a9195123da1413f31c4472`; its SHA-256
`071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73` matches
the Windows source-manifest row. Evidence: raw/API fetch receipts
`mizu_fetch/cf92075f6849488fe01a06e0ff018292ce9dda64227b49ffc085decf1e61c65f`,
`mizu_fetch/a623bfa609b73b142f1d3a0dd124e83ce8a64a06474146aa22995bd91b6576f5`,
`mizu_fetch/343dd19e1307f9bbcc16a4ea7cf1ede2477bc15c8769356e929b95196614cf4a`,
`mizu_fetch/a2653ce6c11553880c4bc4931a5faec34f5253428c4e281ebb214f5091bcb720`,
`mizu_fetch/87a0fb25744582c2409677f781826a319a4b3e9ae52fe41172ccb02fba3898fa`;
byte-level checks `experiments/5e8a7d1b2e314e409b619ab59ad70eee` and
`experiments/7427b05eb04e4529afdf90f47636255e`. The candidate source contains
the cited algorithm, and its pinned `LICENSE` supplies the full MIT grant,
copyright, permission condition and disclaimer. This pins candidate bytes and
terms, not the unrecorded external revision used by the YaRN implementation PR.
The merged PR identifies its exact head commit as
`081f73815fa7d127a6e79fb8fc1a317c9e52405e`; the merge commit
`898aeca90a9bb992f506234cf3b8b7f7fa28a1df` (2023-11-01) is co-authored by
Jeffrey Quesnelle. Its CPU `ggml.c` patch states that the YaRN algorithm is
based on `LlamaYaRNScaledRotaryEmbedding.py` from `jquesnelle/yarn`, and declares
MIT licensing and copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng. This is
an explicit source-file and notice statement for the submitted implementation;
neither the PR body nor the patch pins the referenced file to an upstream
repository revision (`mizu_fetch/e2de7bc6b186ecb391089a5ba80ddcdd9df65bb21bf738f3d5297e68a6fda9b7`,
`mizu_fetch/c2d17afa16a20e400bd8ccb6e0b29bcf05edb1b5fe17494944ba48a60076734d`,
`mizu_fetch/d2074e9005b95c5ef21acca05eb304a515dd0f74b52f0b77bc007ab366404061`).
A later author comment links to `jquesnelle/llama.cpp` commit
`f51eed105de17c31aaf2ff49f6e631483207532e` specifically as the non-finetuned
evaluation commit; it is a benchmark-checkout reference, not a revision pin for
the separate `jquesnelle/yarn` repository (`mizu_fetch/b85d99cacc6b0608041175c38c0ad92e0f74820b09558794b22f79f1e9b920ef`,
comment `1772083454`). The candidate external file and complete MIT notice are
pinned above, and the selected llama.cpp blob and its attribution are exact;
however, the PR history still does not bind the port to a particular external
file revision. A follow-up review of PR issue comments, review comments and
commit history (`mizu_fetch/c57d0b0f0c04e1bcc0577a58e99a7613a0251c79bed99e9bf15e8104a12819f7`,
`mizu_fetch/c5d55eab8b6bdb8f706106d30ceb0a81cc03e5b1c252ac83814d81ab034a1dc5`,
`mizu_fetch/a5b0d97078da37510e71e8e329a1c4d9c301de966f1fda221b9c363fbc521d24`)
found no public upstream source commit pin in the records reviewed. The
single path-history candidate is not proof of the author's checkout or
adaptation input. No producer attestation is available or will be sought; absent
a contemporaneous public import record, the exact historical external revision
remains unproven. Keep that distinction explicit rather than treating a missing
private record as a task dependency. The app's explicit license-page
registrations contain no YaRN entry; before any redistribution, preserve and
account for its separate copyright and permission notice
(`experiments/21413b81ee7044aba5669c2300d30145`,
`experiments/ac5621a3cc6245ae8a4973b1d3e8bbb4`,
`experiments/4ce0b7165ce9475ba1d744418e3872dd`).

At pinned llama.cpp revision
`31424b7cf14604ca65a9195123da1413f31c4472`, the raw-source receipt for
`src/unicode-data.cpp` (`mizu_fetch/2cc3f8f06accfbd18d98dceddc5f4568d458c85866d06277a1803a8b661e2b05`)
reports SHA-256
`5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`, matching
the c938 source-manifest final-page entry above. The pinned generator
`scripts/gen-unicode-data.py` receipt
(`mizu_fetch/ef91b3fca8b4ce6c61b7014556c9ccc888ec7d710b079dab367599f7545f0810`)
reports SHA-256
`a3ac72675619833115058e33a03d0102205fb3b7c4e8e6d79e18ff2ec86dba55`.
The pinned generator's full path fetches `UnicodeData.txt` from the
unversioned UCD `latest` URL, parses categories and case mappings, and uses
Python `unicodedata.normalize` for NFD; its whitespace set is hard-coded, though
its comment points to PropList. `--normalization-only` emits only canonical
tables from `unicodedata` and exits before the HTTP request; full generation
also appends those tables. The function writes `unicodedata.unidata_version`
into the output marker, which is `16.0.0` in the selected output. This identifies
the Unicode database version for normalization only, not the Python
interpreter/build or the historical `UnicodeData.txt` response; it does not
prove those separate inputs were version-aligned
(`mizu_fetch/c6e8b525475ba145f46c28738aeca935b392af5cd4fb5dbdad43be3584ede2e4`).
A bounded replay of the exact generator's `--normalization-only` path under
sandbox Python 3.13.16 / Unicode 15.1.0 emitted 118,685 bytes (SHA-256
`17407fb1e0fad567906053eb0377b4aa973f52b85498ddb527a531e4834cd4ad`), with
922 combining-class, 4,122 decomposition, and 941 composition entries. The
selected file's suffix from its final normalization marker identifies Unicode
16.0.0 and is 120,261 bytes (SHA-256
`298eebd2ca4cff8b2130ce75f7c47e8b042a5686ab5abdeb497792ed7185e60a`), with
934, 4,162, and 961 entries respectively. These measurements use pinned raw
generator/source receipts and bounded experiments (`mizu_fetch/32ea631d3c2e04b0dde78fb774e2ab6aead6f089b8c0f95ac835e876639e56ad`,
`mizu_fetch/9c5c75baafb741f36d915f93746c2a2c394d1255a0b2b09ae7cd23aedc076fdb`,
`experiments/9059f7757026431f87589524b2810ecf`,
`experiments/fae35ba075db4bd2b18786f9b5721bba`). The difference establishes
only that this configured runtime does not reproduce the selected suffix; it
does not identify historical generation inputs, establish notice applicability,
or prove provenance.

The pinned CPython 3.14 replay subsequently passed on publication
`cb32c9a09b06b192c2c1ad00be86b5a070e78dd24e98a2adb39d6d75a4c17463` / SHA
`a079cda9db05bb5dcac9bb8e90f85dee5c23bcc3` (run `43710085821`, job
`132799540888`; status `vcs-read/b45c1c55fc1f49c1923dce335bb6bc6a`, log
`vcs-read/c91dd9890a594ebd8901eeb6b51bc14f`). Hosted Ubuntu 22.04.5 x86_64
used CPython 3.14.0 with Unicode 16.0.0; the exact generator and selected
source hashes matched, and generated output and selected suffix both hashed to
`298eebd2ca4cff8b2130ce75f7c47e8b042a5686ab5abdeb497792ed7185e60a` with byte
equality true. This is bounded normalization-table reproducibility only; it
does not identify the historical generator invocation, UCD response, producer
runtime, or applicable notice.

The path-history response pinned to candidate revision
`31424b7cf14604ca65a9195123da1413f31c4472` lists commit
`10da8c463f735c7eaff904c6474e6cf38dccbe83` (2026-10-14, PR #30390) as the
latest change to `src/unicode-data.cpp`. The pinned PR-files response lists 12
changed paths and 3,985 additions with zero deletions in that file; it contains
no raw `UnicodeData.txt` or Python environment artifact. The generator diff adds
`normalization_tables()`, which reads Python `unicodedata` and emits its version
marker, plus `--normalization-only`, commented to avoid downloading UCD data.
The full-generator path still fetches moving UCD `latest/ucd/UnicodeData.txt`
and its only example is `python ./scripts//gen-unicode-data.py > unicode-data.cpp`.
The diff identifies available input paths but not which mode generated the
committed suffix or the exact Python runtime/build, and it does not bind the
base tables to the historical `UnicodeData.txt` response
(`mizu_fetch/2767fd529434e7516a2d062f10ffd6ee25c5fe2ade3f66682fc9ccd4c484d788`,
`experiments/ef120d17eb9d4c2e81c364ae8aecac3c`).

The PR changes no workflow files. At its exact head, CPU CI configures/builds
with CMake and runs CTest; the reusable package job builds/installs with CMake;
Server sets Python 3.11 for server tests; and Python Type-Check sets 3.11 for
`ty check`. No inspected workflow file or root `CMakeLists.txt` mentions the
generator, its UCD URL, or `--normalization-only`. This establishes no explicit
CI generation/input-capture record, but cannot exclude code hidden in generic
Build/Test commands or a contributor-local run. The CPU, Server, and type-check
run artifact endpoints report zero retained artifacts at audit time. Neither
these CI records nor the PR diff bind the committed output to UCD bytes or a
Python runtime (workflow sources/scans: `mizu_fetch/0d7fe412cd7d1e4bd7aa2882eef8d0fcd85fa6af014ef737f6a186e2cb195ef3`,
`experiments/e6676a2f572741a781a5fdadb66c2971`,
`mizu_fetch/17ee65b8719ec089013733ef0afef166a55c4c4f7e196370d5fdbca97f7336c9`,
`experiments/bc3033e0e30a4ad7a937cdded8a954ed`,
`mizu_fetch/67a63ef944189db1dc922f22911bab39448e9693af36def9e8314025d0b880c9`,
`experiments/1ace605323704993a180eef679df43ad`,
`mizu_fetch/734ff12d8a7ffbd58bfe7a74df0bed68383da93e7e375940fc4f0cfcb9499a73`,
`experiments/ecca4a7e63a54c998b2b69aa5d8caebb`,
`mizu_fetch/221d3ff0be65fd0bdf75869e2a016ae2d3ea8dfc2a8c1a194c2c4153da4b9f80`,
`experiments/00613d173e0e475e8e33e06af645cfda`; run artifacts:
`mizu_fetch/c74612199d59f036de6a29ea62d7913de813fa6f956e1e7115cb9742fb2ce3f2`,
`mizu_fetch/4eda87313329b30810324458edd4087f02cb916a027269eb7e1d04f2dfa47186`,
`mizu_fetch/bc4357d34521a322502ec17b55a6969d1b48421cc0f3a80606ab64d40459e0a6`).

The contributor fork, `sandrohanea/llama.cpp` branch `sandroh/unigram-nfc`, has
five recorded Actions runs across the PR's three commits. Its initial commit
`2e326a2fd8e271055eb72cede7840b3152e8d46c` adds the normalization-only generator
path and 3,985 lines to `src/unicode-data.cpp`. Its only run with an executed job
is Python Type-Check: Python 3.11 setup and `ty check`; its artifact endpoint
shows zero retained artifacts at audit time. The other run on that commit is
`build-cann`, with zero jobs and zero retained artifacts at audit time;
its only workflow job is commented out as disabled. The remaining branch runs
are the same type-check and disabled CANN workflows. These records show no
fork-CI generation command or input capture, but cannot exclude a contributor-
local invocation or bind the historical Python runtime/UCD response (PR/fork
records: `mizu_fetch/7dd9b362b620e65162ef57ec09d26a673b3d3892626f91592d93bc078981ae26`,
`mizu_fetch/d01f6a628dae132a43ab96fece3783e2fcf21d11d9e5a3eb70d14a0bd0ba44c1`,
`mizu_fetch/90abd5345b24a29af7e859baad64b9407ed1e73dce32d7a6321f7439736ef060`,
`mizu_fetch/b4ca59e1be69568ffae9a5d59fbcd380dd0c61b3ce558d6c684c35d0d8cbd878`,
`mizu_fetch/50c4d844f654c76baa9f2eddeb2cb46668d02d8ed72d16085d8207c39c39875d`,
`mizu_fetch/1e9871b7632fc6c774e50c6e34fb59bf49cdc3476b07a73e4fc6d9b811ddab55`,
`mizu_fetch/65054226298bba090db7b7d670f6ed399fd3c69e0edcb47e9be77ad853796dc1`,
`mizu_fetch/da80ce10ef82b7a2f00bcd20cdaa958c43dab7085ac56610896d8de47d3a7260`,
`mizu_fetch/9d78f8d66531284b215c626f0420390d87df6e1241dffa1b45963cd35a134a45`).

The PR description characterizes the implementation and reports 109,825
official/randomized normalization cases but names no generator mode, versioned UCD
inputs, or producer runtime (`mizu_fetch/a81ee896738d948e33e9c54d6aa7c402583fa50d03a2a830012928ab6597b26e`).
Its three review records have empty bodies (`mizu_fetch/6e2a555bd16a8267d8050f7c47478acd5f2875336cb9b5b969b9bd3eb97a355b`).
The PR's 17 issue comments and two inline review comments likewise supply no
invocation, versioned UCD bytes, or Python build. An automated review reports
comparison with unspecified “UCD reference data” and an “older local Unicode 14
database”, without identifying either input; this is a table-consistency claim,
not provenance
(`mizu_fetch/3fd88fa8c871576e8545fb8ced32d16bea313b2877390dbae4625f78b07b8ef0`,
`experiments/c7e7c6b1970141d0b22ffe0d9e2b29d0`,
`mizu_fetch/d24b737101047dcf6ec7b621805faf3e09187c5507a37bc377ffec48e902e303`,
`experiments/e9ddd260a4b9478a8f015c43e15b5618`). Thus the selected base tables
remain unbound to a particular historical UCD response, and the exact Python
interpreter/build remains unidentified (prior source records:
`mizu_fetch/d2614e8e466c08dc626e8705bed0089af29750970b749d81523af8a7db027dd3`,
`mizu_fetch/a5c991ccac2464b13018d35ae2ff316c08ec283cf6998127965590713e408454`).
The exact Windows probe at SHA `d931a6f329ff035e3337b105abc9577234733456`
records the selected `src/unicode-data.cpp` hash in the source manifest
(`vcs-read/aeb3bb547f5d412dafea2abcf15a5ad3`); its 1,420-byte
`generated-sha256.txt` lists 11 Unity units and two version headers, not UCD
inputs or a Python environment (`vcs-read/6e0e959872874f43aea5a79de5a0bcfe`).
The prior retained generator-output audit likewise records output hashes but
not UCD response bytes/version or the Python environment
(`vcs-read/50425157782045f78e96a7f2f4ba0230`,
`experiments/e1af4e40316a44e39e1acaaa09d5595f`,
`experiments/a1b7b1a91d28499192da29757face95a`). Complete data provenance and
applicable notice scope therefore remain unresolved. Unicode License v3 provides a
permissive grant and requires its copyright/permission notice with the Data
Files or associated documentation; that category meets Kotoha's policy if
applicable, but the captured inputs do not settle whether or how these tables
are covered (`assets/licenses/Unicode-3.0.txt`,
`design/specs/dependency_policy.json`,
`sources/search-310eb9337f9a49afbbff1c4d0db22865ffa9f9d103395ea7c94dbd00fa58c593`).
The official `unicode-org/unicodetools` history provides a versioned source
comparison: commit `8e5668798448fab87bab62416f2b18186c40dff5` (“Unicode
16.0→ 17.0”) copies `ucd/dev` into `ucd/16.0.0`; that release tree's
`UnicodeData.txt` has Git blob `64258a37395359c2f8875fdf3432817c1c459c31`,
the same blob as the earlier `dev` file. Its `ReadMe.txt` retains `PUB_DATE`,
`COPY_YEAR`, and `UNICODE_VER` placeholders and points to the terms-of-use page;
the tree-root `LICENSE` identifies Unicode License V3 and says `Copyright ©
2001-2024 Unicode, Inc.` This pins a public UCD 16 data copy and that tree's
repository-level license, not the Python `unicodedata` database or exact
historical notice used by llama.cpp's generator; the output marker and Kotoha's
later CPython license asset do not bind that missing producer input or notice
(`mizu_fetch/11aad434a6f9ecec404e7c68c652f550a351ffdea29c7bfac11d7b5c06ac6e95`,
`mizu_fetch/174505671207ba256d375e28904a2b81725c51b75d9a8458a06f64d14373c492`,
`mizu_fetch/de9b8c74880219181d5d265f1e7f2ea76dfa797a10e7aabfe3aac3db250ef172`,
`mizu_fetch/5868f2459a2515ec68ce3abd70d8059428e851138344294fbc885725511f763a`,
`mizu_fetch/52ea5304eac7c1d665ffef79c14f2cb98d2bd291719945af72fe735ea5834e72`,
`mizu_fetch/210e042e8ccae90604bac7aa7319177723b20caa505fcdec4becc61dda08c060`).

Kotoha currently registers Unicode-3.0 text for the distinct package “Unicode
Bidi Data” and crypto in its in-app `LicensePage`; its test checks those entries,
but no llama.cpp or generated-table registration appears in the app source
(`commands/302be0f0a856496bbd79e355b058517f`,
`commands/14ae9951ea444252bf9ebf69f99916a5`). The existing page is a delivery
route, not evidence that these engine notices are covered.

Separately, Windows application-CI publication
`bc2b91c46c59e6aa402d10d236c8fdd87d2343d8e4051fc7f4a917ad25329e70` / SHA
`48a430f888442ed162987ac2b349ab5a4f59161b` (run `43574939450`) captures
Release `kotoha.exe` (x64, 91,136 bytes,
SHA-256 `5cbaaacf08cf1cee2842b21f4eeddf6d032f6427ef9109c2bf36c44226b6cd15`)
directly imports `msvcp140.dll`, `vcruntime140.dll` and
`vcruntime140_1.dll`; the initial-breakpoint capture records 42 providers,
17 direct imports, six API-set contracts and zero redacted rows. The three
Microsoft C++ runtime providers resolve from `windows/system32`, each at
14.51.36247.0 with signer status `Valid` under cache-only WinVerifyTrust
(`vcs-read/a867727da13749709da2431f432515a9`; summary
`vcs-read/10dc6b6fdbfb4985a04ccd8e5c7888cf`). The log identifies Windows
Server 2025 (`vcs-read/1fec5d1610214c07809d2d867c3d0ba9`). This is a
runtime-present, pre-entrypoint observation on one server image—not Windows 11
behavior, runtime-installation provenance, or redistribution permission.
Operator-confirmed lack of a redistribution basis means no runtime DLL or
installer may be shipped (`operator/kotoha/a-e1ceeae8-r1-1794137634`); Windows
engine adoption remains disabled.

The separately inspected exact Windows x64 probe on publication
`7af8a0d2b7137ed1744cf91ecc2590c8311e30bd8610b3eae392e426956ff9ca` / SHA
`c93832fb23347f50350eb3afd6caa0f796ffa7e0` passed job `132531217461` (status
`vcs-read/deae3dd2ab9a489a83f94e9dbab8bff4`; log
`vcs-read/c3861e006741403c8bc6e06fad4951c9`). Its retained
`windows-simd.json` artifact (`vcs-read/f8a7d12494ee4b01882603ab1ba5d8ec`)
is 752 bytes with SHA-256
`a87b709826c8679172005cc294e80fbd2949791e996d668a7c867605a35ffb43`. It
records the exact file `ggml/src/ggml-cpu/vec.h` with SHA-256
`6afaaa70b626987e15dc37594e434a0cec28437b02391e8f72367239654ec768`, MSVC
`19.51.36260`, x64 Release target `ggml-cpu`, `__SSE2__=false`,
`__AVX2__=false`, `__AVX512F__=false`, `__AVX512DQ__=false`, `__FMA__=false`,
and `selected_branch=none`. The artifact labels its method a CMake File API
Release CXX compile-group preprocessing witness and says source identity is
`vec.h` bytes only. This establishes that bounded compile-group result, not the
upstream archive/revision, full source provenance, runtime dispatch or behavior,
selected-source/license closure, redistribution or Windows support.

Earlier Windows capture attempts failed before producing a branch result; the
`c93832f` artifact supersedes those failures only for this narrow witness. The
capture does not bind the complete source-root contents to the verified archive:
the archive URL/SHA manifest and separate expected `vec.h` digest do not prove
the checked-out source-root identity. Runtime-present observations,
redistribution, Windows 11 behavior and engine adoption remain independent and
unresolved.
The separate macOS application-CI job `132464452966` on SHA
`3cfbd484d16045f8d5d73c7364ed1d2152ff66c5` (exact-SHA status
`vcs-read/52aa297f227a4362a324165b72686a54`) failed in
`NativeExportPanelUITests.testNativeSavePanelIsAccessibleAndCancelPreservesDraft`
before opening the save panel: the test could not find the translation field
after one window-coordinate scroll. The hosted diagnostic reports
`voiceOverEnabled=true`, `axClientTrusted=false`, and missing source-language,
source-text and scroll-view elements (`vcs-read/0f82e5be2e974f5fb23ae06a206b8828`).
No save-panel accessibility, cancellation or draft-preservation assertion ran;
this is a runner/test observation, not user-device behavior or a proven product
root cause. Both engine candidates remain unapproved until their independent
source, notice, legal and runtime gates close.

The previous exact Android probe publication
`20ab85fc177a5dfa821f148cda27dac71473b5e51b486c4e87f9b887f67d9785` / SHA
`59cdc16f38ab3d18cf5a91aeff383b168e7792c4` retained the map, archive/member,
compiler-read and NDK metadata before its DWARF failure. Its manifest and
sidecar agree on map SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`; the
complete artifact inventory is recorded on pages
`vcs-read/7e2e95a3e76545a18644dbfef1225529` and
`vcs-read/b5d6539719b04b2bb41625846b104085`. These archive details remain
historical evidence, not a fresh complete-artifact review of the later run.
The earlier successful emulator observation at publication
`297d605988c1f6867ba745c26ad064ecd0590223952d3eb940abb4f15a0e1baa`
(`vcs-read/57c733d1cb7b4bd39a8c73d74dfefcb8`) resolved `/system/bin/linker64`
imports on Android 15/API 35 x86_64 only. Neither run establishes
physical-device behavior, other ABIs/OS versions, all `dlopen` paths, provider
legal terms or product linkage. Selected NDK archive/member provenance,
complete applicable notices and user-accessible delivery remain unresolved;
no adoption, model redistribution, persistence, privacy, quality or platform-
support claim is authorized.

## Selected-source and runtime audit

**Not approved for product distribution.** This review applies
[dependency_policy.json](../specs/dependency_policy.json), not just root MIT.

### Exact experiment and selected inputs

The detailed selected-source Windows capture below is from exact publication
`f679d5f55a5932db170300e9ed6fcb42949c877b37d84a81b7fbfbb25bee00c2` at SHA
`ef16f3cbc8a9d802ab7d676f6ec41cf93f275911`; its paired Android job failed before
compilation at the then-unfixed CMake target guard. A subsequent exact publication
`820eba2fea04674dae6af0e4f296a730f4116248223915f4a375e94741ac1810` at SHA
`0e08c89d1022a51ad4c815b25bdc46ca20c3a2a8` passed the Windows job and advanced
Android through cross-compilation, emulator start and linker check before the
initial parser failures described above. Newer exact publication
`0d94696cd2df2af8b75319e9393b0b47ed427bb857fa4716247fe4101d355979` at SHA
`85ce0d2e928eec5dd4732c66075e6ca2d557d867` again passed Windows and completed a
narrow Android loader/inference smoke, but strict Android selected-read capture
failed with duplicate canonical dependencies. The Windows byte-counted file manifest below is the historical capture from
`f679d5f` under `windows-x64-engine-probe/build/engine-probe/`, not the
current workflow allowlist:

| Retained file | Bytes / represented inputs | SHA-256 |
| --- | --- | --- |
| `source-sha256.txt` | 27,243 / 302 archive files: 237 C/C++ (including 176 model files), 65 headers | `faf08d710aacca675ffbebd3470592a9ae0efda170d6b4657fcb62fad446eb2c` |
| `generated-sha256.txt` | 1,420 / 11 Unity units and 2 version headers | `878e6081ada8c2be995b98bf382e7b30b3e27c3d77e0cd469e36688ddca9547f` |
| `compiler-summary.txt` | 1,022 / 72 source keys, 581 represented inputs: source 302, generated 13, MSVC 141, SDK 123, Windows 2; 5 tracking logs hashed separately | `3e641af006b845ff846f35ab079d66a9962acb7378d98bb2fa343a6b95612522` |
| `smoke.log` | 10,610 / pinned-fixture validation, loader rejections and one synthetic inference sample | `c38c28a073b4e8b64971c0395685a09636bc6e6e1c27ee22e677abe4380d8736` |
| `linkage.log` | 6,588 / x64 PE headers and direct imports | `6c37378410ba3ab8d5f7b3bde7adeeece15fd33bfeb13bebbb06a87402660285` |

The latest source-manifest digest is unchanged from the independently checked
302-file archive manifest. All 11 raw Unity units and both version headers were
read at this SHA and matched the 13-entry generated manifest. Each Unity unit
includes 16 model files: **176 unique inclusions**, matching the model entries
in the unchanged source manifest and the pinned archive's complete
`src/models/*.cpp` set. The archive-manifest review hashed all 302 selected
regular, nonlink members, matched their sorted UTF-8/LF hash/path projection, and
found no Windows-canonicalized traversal/casefold collisions. This independent
source check and the actual CI build are separate evidence.

The pinned
[`src/CMakeLists.txt`](https://github.com/ggml-org/llama.cpp/blob/31424b7cf14604ca65a9195123da1413f31c4472/src/CMakeLists.txt)
selects these models, not only Qwen2, and 33 separately compiled core files.
The 72 compile units project to 237 archive C/C++ files: llama 33 core + 176
models, ggml-base 9, ggml-cpu 16, ggml 2, simple 1. Projection SHA-256
`97c258eaed98d7f95ba8b67c123136da6e54008efeaab4f79d804aa04a8cfb10`
uses sorted `<lowercase SHA-256>  <archive-relative path>\n`, UTF-8/LF.
The source-only `ggml/src/ggml-cpu/hbm.cpp` key is included, hash
`e5cf5c8327f99ccb58461d8416e27bc38da01d9bd450e48f3df69bd34a81a47c`;
it does not imply additional dependencies. AMX/HBM/tiled files are represented
regardless of whether their conditional bodies survive preprocessing.

Both current version headers declare llama `0.9.0-dev` and ggml `0.29.0`,
with commit macros `ef16f3c` (the published probe source, not the pinned upstream
llama.cpp commit). Generated-manifest keys lowercase `CMakeFiles`/`Unity`;
artifact paths retain case. The summary's source-key fingerprint is
`1bdca7142f8c67bf78ee76e00d819a86b4a2f09542828645ba859913d857d5d2`.

`compiler_reads.py` hashes UTF-8 tracking-log keys and reads, including source-only
keys; missing/empty/malformed logs and missing, non-file, relative, traversing,
escaping or unmapped inputs fail closed. Most-specific canonical roots label
source, generated, MSVC (`vswhere`), SDK (registry) and Windows (required actual
`SystemRoot`, no fallback), with sorted lowercase relative paths. OS reads
(sortdefault.nls/tzres.dll) need not be code; labels are not legal approval.
Key-only records may be valid or truncated: shape alone cannot prove completeness.

At the same exact publication, `smoke.log` records the complete pinned model
terms/card/weight checks, real-loader rejection of missing and truncated GGUFs,
and one generated-only `Bonjour.` sample; it is not a language or quality
evaluation. `executable-sha256.txt` records the tested executable as
`6e697bcc371771d7a0a97947c7c4db110902d8992a9fdd4ee6666edd7d07e881`. Its
file-API evidence selects static llama/ggml/ggml-cpu/ggml-base and the simple
consumer, not common/vendor/optional backend libraries. The exact captured PE
imports below provide runtime-provider evidence for this build, not license or
redistribution approval.

The same-run Windows build log gives a path-level compile/link trace for two
selected sources: `ggml/src/ggml-cpu/ops.cpp` (manifest SHA-256
`071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73`)
compiles to `ops.obj`, which is archived in `ggml-cpu.lib`; `src/unicode-data.cpp`
(manifest SHA-256
`5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`)
compiles to `unicode-data.obj`, which is archived in `llama.lib`. The final
`llama-simple.exe` link command includes both libraries; its recorded SHA-256 is
`6e697bcc371771d7a0a97947c7c4db110902d8992a9fdd4ee6666edd7d07e881`
(`vcs-read/e35e684a2f694fc692a721319790757f`,
`vcs-read/24c1701547b342459f33d64265eeaa77`). These records connect the source
paths to the developer-probe link, not the precise source bytes to object or PE
contents. The retained `compiler_reads.py` hashes current files at paths parsed
from compiler tracking records; it does not capture compiler-read byte streams.
The source manifest and compiler summary bind to one another, but only hashes of
the five compiler tracking files are retained; raw tracking files, object files,
static libraries and a link map are absent (`vcs-read/a4761d98a1c74691a2c7c70e9970dbfa`,
`vcs-read/73a43f6f1e554dcda999db891d2c0ccb`,
`vcs-read/e83b565cdaae43429c477ba49d2d8928`). Accordingly, the executable hash
does not prove exact hash-to-object binding or that the particular YaRN/table
sections survived linking. The build log also contains MSB8027, warning that
`src/llama.cpp` and `src/models/llama.cpp` collide at the same object output;
the probe is not an unqualified build-correctness result.

`generated-sha256.txt` contains eleven CMake Unity translation units and the two
version headers, not the Unicode table or its producer inputs
(`vcs-read/ee38c0189c0645bb82f06c77d6f30584`). `src/unicode-data.cpp` is a
committed compiler input in this probe; the generator itself, its moving UCD
response, and its invoking Python `unicodedata` version are not recorded as
build inputs. The separate Unicode audit below traces the pinned generator and
explains why historical data identity, notice applicability and delivery remain
open. More generally, the Windows compiler reads and source/Unity projection do
not establish actual intrinsic preprocessing, complete runtime redistribution
or license/notice closure. The separate Android archive/member inventory below
identifies its map-selected archives, but not surviving executable sections or
legal/runtime closure. Product integration, quality and privacy are also
unverified. Adoption gates remain open independently for each platform.

### Android API 35 x86_64 selected archives and runtime

The exact publication and archive inventory above establish this **developer
probe** selection only. `ndk.properties` records NDK r28c (`28.2.13676358`;
`vcs-read/88ac4b9e07df4d4fa801a67663708777`). `compiler.log` identifies clang
19.0.1 based on `r530567e` and Android LLVM project commit
`97a699bf4812a18fb657c2779f5296a4ab2694d2`
(`vcs-read/783cc1253f92473ea59df0446e1ba9d9`). `link-inputs.txt` names the four
engine archives (`vcs-read/135c0fac899e415bbec2ccb57544a1ef`); the map-derived manifest additionally records the selected NDK
builtins, `libunwind.a`, `libc++_static.a`, and `libc++abi.a`, with exact member
sets and archive hashes. The linker-map sidecar and manifest agree, but the
complete raw map has not been independently assembled/rehashed, and map members
are not proof of retained executable sections.

The earlier exact run's `linkage.log` identifies ELF64 x86_64, interpreter
`/system/bin/linker64`, and `DT_NEEDED` imports `libm.so`, `libdl.so`, and
`libc.so`. Its explicit Android linker query records `linux-vdso.so.1` and maps
runtime SONAMEs to Android 15 provider paths with hashes
(`vcs-read/fed9e003654c46edb91d72c34596b3f2`). Those historical details are
emulator-only observations, not bundled NDK archives or full closure.

The current workflow replaces raw Android linkage/smoke output with two bounded
normalized files. `android-linkage.json` binds the executable digest to its ELF
class, machine, interpreter, and ordered `DT_NEEDED` names; a strict parser
consumes bounded `llvm-readelf` output without retaining it. After the owned
API 35 x86_64 emulator run succeeds, `android-runtime-providers.json` records
its build fingerprint, each linker-resolved SONAME/provider path/SHA-256, vDSO
presence, and pass flags for the missing-model, truncated-GGUF, and narrow
translation smoke. It excludes load addresses, raw logs, and generated text.
These selected imports/providers do not establish all `dlopen` paths, static
members, legal closure, product behavior, or support beyond this exact probe;
the new artifact contents await a hosted run.

On failure, the Android and Windows workflows stream selected command output
through `safe_command.py`; it scans a bounded prefix and tail for fixed error
markers and discards all text. Only `failure-*.json` metadata (stage, command
identifier, exit code, byte counts, scan truncation, and allowlisted categories)
is uploaded. Categories are triage hints, not a diagnosis; raw diagnostic text is
not emitted or uploaded, and paths or excerpts are not retained.

The NDK r28c release page identifies `clang-r530567e` and directs users to the
installed `clang_source_info.md`. The Android Clang toolchain guide explains that
this file identifies the LLVM project commit, cherry-picks and downstream changes.
The exact r28c `platform/ndk` `docs/Toolchains.md` says the shipped LLVM toolchain
is built separately, checked into the Android tree as a prebuilt, then repackaged
and modified for the NDK (including deleting non-NDK runtimes and installing the
NDK sysroot; fetch receipt `42acb3e53b5b1aad89155443ea26f1d2af7015db3e28e07b96c5ef894411fa5c`,
decoded in `experiments/1e60b6b383004323a2c7408c03ea2c2e`). This makes the
installed-member-to-prebuilt and NDK-repackaging/postimage mapping necessary:
the LLVM base commit and patch list alone cannot establish the selected shipped
archive bytes. Android NDK C++ documentation describes `libc++` as LLVM's standard
library and states the LLVM Project is under Apache License 2.0 with LLVM
Exceptions. These general statements are not a hash-bound license record for the
selected archive members. Earlier probe artifacts omitted the exact
`clang_source_info.md`, NDK package metadata and license/NOTICE files. The workflow
now runs a bounded capture
of `source.properties`, `package.xml`, required
`clang-r530567/clang_source_info.md` and `clang-r530567/NOTICE`, plus regular
license/notice/copying/copyright-named records at the NDK root and under
`toolchains/llvm/prebuilt/linux-x86_64`. It retains `ndk-terms/manifest.json`
and the original bytes under `ndk-terms/records/`; the manifest hashes and sizes
every record. The configured 64-file/16-MiB bounds fail closed. The exact
Android API 35 x86_64 job for publication
`3dc2ba80dd8f8b01bea7c80f5abf113668f9a751f9184359d0ef1e118c908d5b` passed, and
its selected-member contribution evidence is recorded above. This validates the
bounded capture, not the terms records' applicability to linked members. The
source/member/patch mapping and complete applicable per-file terms remain open.
Do not infer complete license
classification from docs or from `libc++`'s name. **Android engine adoption
remains disabled** pending exact source/terms/notices, any third-party exceptions,
binary/runtime closure, and platform-specific review. The official reference
points are the [NDK r28c release](https://github.com/android/ndk/releases/tag/r28c),
the [Android Clang toolchain guide](https://android.googlesource.com/toolchain/llvm_android/+/main/README.md),
and the [NDK C++ library support guide](https://developer.android.com/ndk/guides/cpp-support);
these guides are explanatory, not substitutes for the exact package records.

#### Exact source/object/notice samples

For all samples below, `source_hash_scope` hashes the primary compile-command source
path at post-build capture, not as a compiler-time byte attestation;
`member_hash_scope` hashes the matched build object at capture time, not as a
link-time attestation. Archive names below denote recorded path associations;
thin archives store external object paths, not member bytes. The separate
contribution summary reports output-section contributions;
neither hash joins nor section counts prove function retention or Kotoha runtime
use (`vcs-read/1027e83589444ceb9b68bb3b890c976a`,
`vcs-read/e4d49ccb959244f59a51eec9ba801daf`).

##### Unity-object source coverage gap

The Android API 35 x86_64 probe at SHA
`b7b3508b3c21a5e69d37d95b24b85abec46647b9` has 11 `libllama.a` Unity
objects with nonzero `.text` contributions
(`vcs-read/b6bb8df87ac444f38394765ebe858d8f`). The retained
`android-build-member-sources.json` records generated `.cxx` units as the
objects' primary compile sources (`vcs-read/dead712998c1476985ae01fb0d10c03d`);
the exact artifact inventory retains no per-unit direct-include projection
(`vcs-read/93fd933cfb444025888e023bc60e2ba7`). Consequently, the standalone
`.cpp` source/member examples below do not establish which upstream source
files are constituents of those Unity objects. No constituent-source hashes
or per-file section contributions are established. This is a source-membership
gap only: it does not establish header closure, function retention, runtime
use, notice applicability or legal clearance. The Android capture writer now
emits a bounded schema-3 direct-source projection for generated CMake Unity
units, joined to the wrapper and selected member/object identities. That applies
only to a future capture; the historical probe was not rerun to fill the gap.

##### `ops.cpp`

The fixed-schema `android-build-member-sources.json` for the Android API 35
x86_64 probe at source SHA `b7b3508b3c21a5e69d37d95b24b85abec46647b9` records
`ggml/src/ggml-cpu/ops.cpp` SHA-256
`071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73` alongside
member/object `ops.cpp.o` SHA-256
`eb2e915f1d3a6065c462a2da08c4fcd69450a82a8b30d569d6668247af5a389e` in
`libggml-cpu.a` (archive SHA-256
`b29da52065738fb5cac10e86c138824bbaa1094396d592b08bc98f21005439fd`). The
immutable upstream file at commit
`31424b7cf14604ca65a9195123da1413f31c4472` was fetched and independently
hash-matched to that source SHA (431,084 bytes; `mizu_fetch/3bddf445e1a6f483dd54c6a46be774a524ad5ef382485b4b2585b998e104c7bd`,
`experiments/def596e70a8a431ba66d63ce828a70a4`). The normalized linker
contribution summary for this probe records 147 nonzero contributions from
that archive member, including `.text` (`vcs-read/ee2f37c177ed42e09dc82b6fdfddd2be`).
This is object/member-level evidence, not function-level retention, a `ggml_v_expf`
branch witness, or Kotoha runtime integration.

A bounded marker scan of the exact source found one copyright/license statement:
line 6170 comments that the YaRN algorithm is based on
`LlamaYaRNScaledRotaryEmbedding.py` from `github.com/jquesnelle/yarn` and says
“MIT licensed. Copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng.” No other
matches were found for the scan's fixed notice-marker set
(`experiments/def596e70a8a431ba66d63ce828a70a4`,
`experiments/73b37794cc634bbeb21c1702596079eb`). This is source-file text, not
an independent license text or a legal conclusion. Because the retained link
summary is not function-granular, it does not establish that the YaRN routine
survives in the executable or that this notice is applicable to a selected
product component. Component notices, complete selected terms, runtime closure,
and distribution review remain open; engine adoption stays disabled.

##### `repack.cpp`

For the same Android probe, the fixed-schema `android-build-member-sources.json`
records `ggml/src/ggml-cpu/repack.cpp` source SHA-256
`159d4e6e863ca3d39e0ba0ab4fa3b10be7d0c778f6d59f2baea07dcab00c744a` alongside
`repack.cpp.o` member/object SHA-256
`9ddb4aacaa8cc75a31e1e7c45cada9a0c90f9ac1497d76dba6912ec8f862b6bf` in
`libggml-cpu.a` (archive SHA-256
`b29da52065738fb5cac10e86c138824bbaa1094396d592b08bc98f21005439fd`;
`vcs-read/4444455d54324095bfc7eb342740d78d`). The immutable upstream source
at commit `31424b7cf14604ca65a9195123da1413f31c4472` matches that source SHA
(213,807 bytes; `mizu_fetch/7af5be974177975913392453385cc1f7f469388449ea62f47822d625d97cfac0`,
`experiments/aa0ea1f455904561bb61a7a1dd88b33a`). The normalized contribution
summary reports `.text` contributions from this member
(`vcs-read/ee2f37c177ed42e09dc82b6fdfddd2be`); this is not function-level
retention, Kotoha runtime integration, or distribution proof.

The bounded source scan found no hits for its fixed copyright/SPDX/license/
permission marker set. At the same immutable revision, root `LICENSE` is
SHA-256 `94f29bbed6a22c35b992c5c6ebf0e7c92f13b836b90f36f461c9cf2f0f1d010d`
and begins with “MIT License” and “Copyright (c) 2023-2026 The ggml authors”
(`mizu_fetch/f435271d3a54c512f00b0befb452f1d797c5db6f72aa18e3aefaf411eec10ff8`).
This root notice is separate from source-file marker evidence and does not by
itself establish member-level notice applicability or legal clearance. Complete
notice/rights mapping, runtime closure and distribution review remain open;
engine adoption stays disabled.

##### `arch/x86/quants.c`

For the same probe, the fixed-schema `android-build-member-sources.json`
records `ggml/src/ggml-cpu/arch/x86/quants.c` source SHA-256
`777d0a4c1caf0e5b2589e8e77eb376a10691155deb5589d981838f9fef286c52` alongside
`quants.c.o` member/object SHA-256
`b2c92fadb4829898814098e30e2ae979d919dd7a4d384d8ca06c5a27b607c584` in
`libggml-cpu.a` (archive SHA-256
`b29da52065738fb5cac10e86c138824bbaa1094396d592b08bc98f21005439fd`;
`vcs-read/4444455d54324095bfc7eb342740d78d`). The immutable upstream file at
commit `31424b7cf14604ca65a9195123da1413f31c4472` matches that source hash
(200,035 bytes; `mizu_fetch/df7e4fdb097ef860d5e247efc8a1256b35544e802d3f0be8b1b993b65016c687`,
`experiments/0ba1a64da25d4480878df17f0bb749f0`). The normalized contribution
summary records 34 nonzero contributions from the member, including `.text`
(`vcs-read/ee2f37c177ed42e09dc82b6fdfddd2be`). These are source/member/section
records, not function-level retention, product execution, or distribution proof.

The finite source scan found no matches for its copyright, SPDX, license,
permission, attribution-source and author markers. The root `LICENSE` record at
the same pinned revision is identified above; it is separate from source-file
marker evidence and does not establish member-level notice applicability or
legal clearance. Complete selected notices, rights, runtime closure and product
integration remain unresolved; engine adoption stays disabled.

##### `ggml/src/ggml.c`

The same fixed-schema Android manifest records `ggml/src/ggml.c` source SHA-256
`c1e5efc6e21fbfa967b19dff2d3a3dd765cb937696bd74bc9417eb8a1ac5989f` alongside
`ggml.c.o` member/object SHA-256
`440937c1354ff5c8216d91252967ff79c31ead8bf474474d244ed759666ed30d` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/9310ddd5aeb44ee39ad66c60a18f4d12`). The immutable upstream file at
commit `31424b7cf14604ca65a9195123da1413f31c4472` matches the source hash
(267,312 bytes; `mizu_fetch/1d10fc56ed596b715dcca6c2fe27db17680f683507d254889a4d7d5acbaaf0a6`,
`experiments/560ec8ffabd94df8a9c18e0b2a668c3e`). The normalized contribution
summary records 331 nonzero contributions from this member, including `.text`
(`vcs-read/ccf0ba1c0a0944ef855773ff4a422d9f`); that remains object/section-level
evidence, not function-level retention or Kotoha runtime integration.

The finite source marker scan found no copyright, SPDX, license, permission,
attribution-source or author hits. The same-revision root `LICENSE` record above
is separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `ggml/src/ggml-quants.c`

The fixed-schema Android manifest records `ggml/src/ggml-quants.c` source
SHA-256 `bcda33625707fdfcb1367cdd2bb1a2f017430162ec9623abc84ad17459698f73`
alongside `ggml-quants.c.o` member/object SHA-256
`98cdcc6405f01b6569472a9f9b67d5c4d2bfe18158d1bb200e3da5e66329f5fc` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/9310ddd5aeb44ee39ad66c60a18f4d12`). The immutable upstream file at
commit `31424b7cf14604ca65a9195123da1413f31c4472` matches that source hash
(228,271 bytes; `mizu_fetch/eadd70d0ea26cb84fa531b128d24cffc042193937e64ce7421228f1caad9e60b`,
`experiments/3a9c933027a742469f894d429e54721f`). The normalized contribution
summary records 115 nonzero contributions, including `.text`
(`vcs-read/ccf0ba1c0a0944ef855773ff4a422d9f`); this remains object/section-level
evidence, not function-level retention or Kotoha runtime integration.

The finite source scan found no copyright, SPDX, license, permission,
attribution-source or author marker hits. The same-revision root `LICENSE`
record above is separate from source-file evidence and does not establish
per-member notice applicability or legal clearance.

##### `ggml/src/ggml-backend.cpp`

The fixed-schema Android manifest records `ggml/src/ggml-backend.cpp` source
SHA-256 `7ea26359e7eda6957227d6e4c2a24a96aed622cbbca300b066580f7f3d95df5e`
alongside `ggml-backend.cpp.o` member/object SHA-256
`36ff73ab32c903fc21571214a107f54ae83ae7f7ca5f0fc2fc148f982fd3fba9` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/9310ddd5aeb44ee39ad66c60a18f4d12`). The immutable upstream file at
commit `31424b7cf14604ca65a9195123da1413f31c4472` matches that source hash
(112,363 bytes; `mizu_fetch/10124105f92041b0ffedcdbef2496b31992044d48a16469d290594cbf6af9348`,
`experiments/9e37d5e00c154b00a06cd4036ea75f07`). The normalized contribution
summary records 146 nonzero contributions, including `.text`
(`vcs-read/ccf0ba1c0a0944ef855773ff4a422d9f`); this is object/section-level
evidence, not function-level retention or Kotoha runtime integration.

The finite scan returned four matches, all ordinary prose uses of `based on`
(at lines 1328, 1363, 1366, and 1732); it found no copyright, SPDX/license,
permission, attribution-source, or author markers. The same-revision root
`LICENSE` record above is separate from source-file evidence and does not
establish per-member notice applicability or legal clearance.

##### `ggml/src/ggml-backend-meta.cpp`

The fixed-schema Android manifest records `ggml/src/ggml-backend-meta.cpp`
source SHA-256 `7a5d925ad39219d96c6e9887aadaeb7aad29ae6f23802f59b99331703c07b35a`
alongside `ggml-backend-meta.cpp.o` member/object SHA-256
`bb3e9cf9a17d6a40134efab282b03e4124eab8e0e7cd38d0d32d19e65de60279` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/9310ddd5aeb44ee39ad66c60a18f4d12`). The immutable upstream file at
commit `31424b7cf14604ca65a9195123da1413f31c4472` matches that source hash
(123,802 bytes; `mizu_fetch/5f590edd0f1fad83d8122df9a584803ef52fe27ca98e09ddbf2cf456a0371917`,
`experiments/3a3bc4defc79468d8200df849c87f74a`). The normalized contribution
summary records 157 nonzero contributions, including `.text`
(`vcs-read/ccf0ba1c0a0944ef855773ff4a422d9f`); this remains object/section-level
evidence, not function-level retention or Kotoha runtime integration.

The finite source marker scan found no copyright, SPDX, license, permission,
attribution-source, or author hits. The same-revision root `LICENSE` record
above is separate from source-file evidence and does not establish per-member
notice applicability or legal clearance.

##### `ggml/src/ggml-cpu/ggml-cpu.cpp`

The fixed-schema Android manifest records source SHA-256
`ccf382d3fbf126b5ddb5850a0a970656fb24e00587da4003419439277c91cd01`
alongside member/object SHA-256
`c073c1bf10e4eeba906229393922d80a5c67c4c5a44971056c9f5ea392934e48` in
`libggml-cpu.a` (archive SHA-256
`b29da52065738fb5cac10e86c138824bbaa1094396d592b08bc98f21005439fd`;
`vcs-read/e4bb1f83b9b94c3ab2fff2537c0ca212`). The immutable upstream source
at commit `31424b7cf14604ca65a9195123da1413f31c4472` matches that hash
(25,005 bytes; `mizu_fetch/9f09bf7c30b20482ebfa6b61cae402c915f5aad005db53a06415dbc52513dd6f`,
`experiments/7facc135decf4d3790ed084cdfce8220`). The normalized contribution
summary records 79 nonzero contributions, including `.text`
(`vcs-read/d4562b7f1f644c0d93272744e8c6d280`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, permission,
attribution-source, or author hits. The same-revision root `LICENSE` record
above is separate from source-file evidence and does not establish per-member
notice applicability or legal clearance.

##### `ggml/src/ggml-cpu/ggml-cpu.c`

The fixed-schema Android manifest records source SHA-256
`a498026d9138c271de877e0f6b99805693c640e4c4c4c82f480e42578d3ab9b5`
alongside `ggml-cpu.c.o` member/object SHA-256
`a4959a235185fd246d794368d47079d1c239daee8ae222d6bbfe0a4c6f16b5d3` in
`libggml-cpu.a` (archive SHA-256
`b29da52065738fb5cac10e86c138824bbaa1094396d592b08bc98f21005439fd`;
`vcs-read/e4bb1f83b9b94c3ab2fff2537c0ca212`). The immutable upstream source
at commit `31424b7cf14604ca65a9195123da1413f31c4472` matches the recorded hash
(133,583 bytes; `mizu_fetch/6444da3f00c58543a2145df41d2812800e3dfdc2ef0dca74f272229f4d43da9d`,
`experiments/f8b74d35952b4599825874ec7bb2310e`). The normalized contribution
summary records 72 nonzero contributions, including `.text`
(`vcs-read/d4562b7f1f644c0d93272744e8c6d280`). These are source/member and
object/section facts, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, permission,
attribution-source, or author hits. Its three `based on` matches are ordinary
comments about loop/work distribution and load (lines 1433, 1443, and 3231);
they do not name an attribution source. The same-revision root `LICENSE`
record above does not establish per-member notice applicability or legal
clearance.

##### `ggml/src/ggml-backend-reg.cpp`

The fixed-schema Android manifest records source SHA-256
`1436b46bd1e8355345d454baa4b40069be73e9cb09a3a188d32426ea1e1037fe`
alongside `ggml-backend-reg.cpp.o` member/object SHA-256
`dd8d41fb119cb131ea3532a2ef836d6c0207b14f914c6c506dc8de5fc1c18b8a` in
`libggml.a` (archive SHA-256
`57d605a6802b44fc0471886800d68f7359504bb9fd655ea290c68090c0934f7b`;
`vcs-read/e4bb1f83b9b94c3ab2fff2537c0ca212`). The immutable upstream source
at commit `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(18,091 bytes; `mizu_fetch/c69558d7f7e1a7c475246f147ac8aaae945b9f31890c83cd7ecf17f13f79cc71`,
`experiments/0d895441f5194ab4bd0030bbf00f861c`). The normalized contribution
summary records 69 nonzero contributions, including `.text`
(`vcs-read/d4562b7f1f644c0d93272744e8c6d280`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, permission,
attribution-source, or author hits. The same-revision root `LICENSE` record
above is separate from source-file evidence and does not establish per-member
notice applicability or legal clearance.

##### `ggml/src/ggml-opt.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `e35fd27856e37f3611d3bc6f17ee963be51bfe92bec96fad0a9fa2c7ebbe9c46`
with member/object SHA-256
`c65332fb6014253a14db2e3de38268c95eb30141851f43bf78ad09a96abae074` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/848da7cdf92b4a12aef53d2cfce8706d`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(42,081 bytes; `mizu_fetch/d95805d17d7af7211c3984a9bd8705253889a7c49f160002dd0143f7b782b898`,
`experiments/fb5a87f6aab044d6b17036a187daa29b`). The normalized contribution
summary records 9 nonzero contributions, including `.text`
(`vcs-read/c4ef3e9e5acc4023994d26d1ad73471a`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `ggml/src/ggml-threading.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `13a18d885393722b7c9f42d4cf8575a4d41699926d656f78a867fa4fac9dad20`
with member/object SHA-256
`3dbcbf7166a62e4bb982f1cfe2b83e96fbacb64ce97789b106bdf2294dfccfb7` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/848da7cdf92b4a12aef53d2cfce8706d`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(250 bytes; `mizu_fetch/9a4ec8bd39f74ae0599f62fb52757404f742c34e971902b18aef6865586f245e`,
`experiments/6c98f84510a74616935fff076178ddf6`). The normalized contribution
summary records 10 nonzero contributions, including `.init_array` and `.text`
(`vcs-read/c4ef3e9e5acc4023994d26d1ad73471a`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `ggml/src/ggml-alloc.c`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `9664bda3e9c4223f5c94ebfeb3c0381f0065a5091ddae707c09a800f7e419a39`
with member/object SHA-256
`9fa692c116ec08d466ece7707b1a1b238e21015b31de339d60b002d671c7c14f` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/848da7cdf92b4a12aef53d2cfce8706d`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(45,068 bytes; `mizu_fetch/7efb2b25a5f2426dc02afddd24088ac6161cd0e0ee54d1c6fb5ae8f6b05fd97e`,
`experiments/408b6131ae2b440dac9619ba2d7110f5`). The normalized contribution
summary records 29 nonzero contributions, including `.text`
(`vcs-read/c4ef3e9e5acc4023994d26d1ad73471a`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `ggml/src/gguf.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `51bd966ab0494aa20d4087975f17d8b9b8ed9c4b63d7cbffe9315ed45de5dd78`
with member/object SHA-256
`cb18da92605b5cdecab8cd1cc1abf3e68eb162a4610189cb5dec547509dd413c` in
`libggml-base.a` (archive SHA-256
`cc01e210ab7ad83c3f41e13459352e33f63856e8e57445ff3ef44ae6c5789611`;
`vcs-read/848da7cdf92b4a12aef53d2cfce8706d`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(60,086 bytes; `mizu_fetch/8494b5062bb03189eb08799a068faf5dd22a2548b5c8e6d9b58f36ce0054892e`,
`experiments/ace31664591c48ad80e32fc844d472d4`). The normalized contribution
summary records 250 nonzero contributions, including `.init_array`, `.rodata`,
and `.text` (`vcs-read/c4ef3e9e5acc4023994d26d1ad73471a`). This is
object/section-level evidence, not proof of function retention or Kotoha
runtime use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `ggml/src/ggml-backend-dl.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `acd76df8b83bcdef6807bc7b0520f57b379d61b4ff1027c04aa4d140d16ad07f`
with member/object SHA-256
`f308f558ab2fb9e7cd2061467de8a5220fd53b7beb6a1680d8a70457dea6e100` in
`libggml.a` (archive SHA-256
`57d605a6802b44fc0471886800d68f7359504bb9fd655ea290c68090c0934f7b`;
`vcs-read/b90da9fc73b543a08903f805d6573695`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(1,051 bytes; `mizu_fetch/a7d1580af6456e145015440a7791d2059a8544379f9e7a91c0fe27a778c45516`,
`experiments/0d025d1a82d14fa19929dca6b0d7ec3c`). The normalized contribution
summary records 11 nonzero contributions, including `.text`
(`vcs-read/4dfd504330d94e07853b9bbef669179a`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `src/llama-arch.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `d7a123dc2e146d09a3d17bc751020e0e669e72534867d18da8eb3afbb454dc57`
with member/object SHA-256
`9cf199675108a6533ad1b5f579779d7a9c38dc0b2874fde298fa3d40d514c884` in
`libllama.a` (`vcs-read/4c9c96a534fc492c9436b58903294c12`). The immutable source
at revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest
hash (108,115 bytes; `mizu_fetch/2f01e7842a1eb0fa7ea29ef3762a99051868be3ecc7adb06fabdb6b0a51b907a`,
`experiments/12ab29bdeeab4fbfad93d174f141bf0d`). The normalized contribution
summary associates this member with archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and
reports 56 contributions across `.bss`, `.data.rel.ro`, `.debug_abbrev`,
`.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`,
`.gcc_except_table`, `.init_array`, `.rodata`, and `.text` sections
(`vcs-read/c295706b0ded4f8a8f6c36cec41bcc0d`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The bounded keyword scan found three broad hits: `general.author` and
`general.license` metadata-key strings (lines 204 and 208), and an ordinary
comment describing routing/input semantics “based on token vs embd input”
(line 1418). Their immediate contexts are recorded in
`experiments/b6289fedf53d4a11ba1827aadd578757`; no copyright, SPDX, permission,
or prose attribution marker was found. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `src/llama-batch.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `ac3f32840d972f706dd22ac9c4f3105e26fb133b39f62633984faec6ede17196`
with member/object SHA-256
`f2230eabd415fe10d9db40dd9c3f1bd13658f6836737976a7d110f630aa5d713` in
`libllama.a` (`vcs-read/4c9c96a534fc492c9436b58903294c12`). The immutable source
at revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest
hash (49,786 bytes; `mizu_fetch/1cce7dee86ed094c3e5305812cc5d98795cafa29501fd314b34d2eb2fa49cd9d`,
`experiments/f46f26795fe34a48983d65a3c98deed0`). The normalized contribution
summary associates this member with archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and
reports 118 nonzero contributions across `.data.rel.ro`, `.debug_abbrev`,
`.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`,
`.gcc_except_table`, `.rodata`, and `.text`
(`vcs-read/d0fcd0b5b78a490c94b7936e6af117fa`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The bounded scan for copyright/SPDX, license/notice/permission,
author/attribution, “based on”, derived/adapted-from, contributor, Apache, and
“all rights reserved” terms found no hits. The same-revision root `LICENSE`
remains separate from source-file evidence and does not establish per-member
notice applicability or legal clearance.

##### `src/llama-chat.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `0029616465e6d641c1e75a0e0e6e132f3ea6177593735d7f16c89e7edfbbe9a8`
with member/object SHA-256
`04b593d037f4e7e500ba5ec934435b97ff5e0b2e54a17b9bb67ae945826f0fe9` in
`libllama.a` (`vcs-read/4d7cf5228e624bd48f712eb6f411ba30`). The immutable source
at revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest
hash (41,872 bytes; `mizu_fetch/e22418bcd1598d693f9daafa64364e0cf9588cbe2b5b392e9b1819f176991fde`,
`experiments/e3710307cc7b40c79db2987bf44ab24f`). The normalized contribution
summary associates this member with archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and
reports 31 nonzero contributions across `.bss`, `.data`, `.debug_abbrev`,
`.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`,
`.gcc_except_table`, `.init_array`, and `.text`
(`vcs-read/93ebe4ce01634ce986c067faf815eb18`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The bounded scan for copyright/SPDX, license/notice/permission,
author/attribution, “based on”, derived/adapted-from, contributor, Apache, and
“all rights reserved” terms found one broad hit: an ordinary comment at line
821, `// OpenAI MoE (based on Harmony chat template)`. No copyright, SPDX,
license, notice, permission, author marker, or prose attribution block was
found. The same-revision root `LICENSE` remains separate from source-file
evidence and does not establish per-member notice applicability or legal
clearance.

##### `src/llama-context.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `1dcd0f5f00cb9d0b030fa3450a89e58d98003040faf7f612f03b7d82b3683da1`
with member/object SHA-256
`7c1ae6fa071ce6d65939aa2c1bbeb7005f9c127aa3eb9dfb4b4152207e29bf85` in
`libllama.a` (archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7`;
`vcs-read/b90da9fc73b543a08903f805d6573695`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(180,992 bytes; `mizu_fetch/2e2064e6f0ec27194f8e337f678f681663641881119e66cfebfc40a16aa00dc1`,
`experiments/4025e9be55f94ca0a25c8c4c843ff2d2`). The normalized contribution
summary records 250 nonzero contributions, including `.rodata` and `.text`
(`vcs-read/4dfd504330d94e07853b9bbef669179a`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `src/llama-grammar.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `f21bd5f6017c70d2ad7358f662fc105043b1188ebbd6a147bb1d0e9a124da8b5`
with member/object SHA-256
`b4a9b49d82944bd8091c8f056f349cb00f457d3726fa4287c40e2e352605c14a` in
`libllama.a` (`vcs-read/4d7cf5228e624bd48f712eb6f411ba30`). The immutable source
at revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest
hash (59,608 bytes; `mizu_fetch/f2a3147a84e492147ba291b046a630aeb9b7b54fd38fca043b6f5e6246895e7f`,
`experiments/41e28f1ce0014cbabebe44ee3886d6c6`). The normalized contribution
summary associates this member with archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and
reports 97 nonzero contributions across `.data`, `.debug_abbrev`, `.debug_info`,
`.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`, `.gcc_except_table`,
`.rodata`, and `.text` (`vcs-read/93ebe4ce01634ce986c067faf815eb18`). This is
object/section-level evidence, not proof of function retention or Kotoha
runtime use.

The bounded marker scan for copyright/SPDX, license/notice/permission,
author/attribution, based-on, derived/adapted-from, contributor, Apache, and
all-rights-reserved terms found no matches. The same-revision root `LICENSE`
remains separate from source-file evidence and does not establish per-member
notice applicability or legal clearance.

##### `src/llama-graph.cpp`

At upstream revision `31424b7cf14604ca65a9195123da1413f31c4472`, the
receipt-bound source fetch returned 165,324 bytes with SHA-256
`1d894cf90ed480bee189c171e6447fb23cbf2d53f369cf1678bf2d4353f6adc2`
(`mizu_fetch/319859138d43a198fe87a50d0ffae9d8f6b1047aeafd18b544254d2baae0c540`;
recomputed in `experiments/84902864386c4972b921e0226a1622fe`). The Android API 35
x86_64 source/member manifest records the same source SHA and object/member SHA
`8b9c91981e0f9d3f1778f8599c15df718dc4884c41e361b660ca033643c83eb9` for
`llama-graph.cpp.o` (`vcs-read/229b6f3939e449b184e32935f5178fb5`). The normalized
contribution summary associates it with `libllama.a` SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and reports
365 nonzero contributions across `.bss`, `.data.rel.ro`, `.debug_abbrev`,
`.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`,
`.gcc_except_table`, `.rodata`, and `.text`
(`vcs-read/308e39bd06964d22b42fcca0075978bf`). These are capture-time source/member
joins and section contributions, not compiler-time identity, function retention
or runtime-use evidence; the thin archive records external object paths, not
member bytes.

The bounded case-insensitive marker scan found zero copyright/©, SPDX, license,
notice/permission/warranty, author/attribution/redistribution, Apache, or
all-rights-reserved hits. Its only derived/adapted/based-on/contributor-group
match was line 2778, the ordinary comment “select one of the 3 inputs, based on
the batch contents.” The marker scan establishes neither complete provenance nor
notice applicability or legal clearance (`experiments/84902864386c4972b921e0226a1622fe`).

##### `src/llama-io.cpp`

The fixed-schema Android API 35 x86_64 source/member manifest records source
SHA-256 `4ed1a8b75a4e82dd765f7b6ca8970bb8a2ae371c56c833af0355231072e70045`
with member/object SHA-256
`3551e5562a46ba5d606a351b45ec67e358da9e66b92c61076617f23c74f259de` in
`libllama.a` (archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7`;
`vcs-read/b90da9fc73b543a08903f805d6573695`). The immutable source at
revision `31424b7cf14604ca65a9195123da1413f31c4472` matches the manifest hash
(447 bytes; `mizu_fetch/3a5156192318a755126bd1492598f205f82517cf3a532959a82249087883c71c`,
`experiments/f04ce1561ffb48aeaa977b954fde2b4f`). The normalized contribution
summary records six contributions, listing debug and exception-table sections
but no `.text` (`vcs-read/4dfd504330d94e07853b9bbef669179a`). This is
a fixed-summary observation, not proof of function retention or Kotoha runtime
use.

The finite marker scan found no copyright, SPDX, license, notice, permission,
attribution-source, or author hits. The same-revision root `LICENSE` remains
separate from source-file evidence and does not establish per-member notice
applicability or legal clearance.

##### `src/llama-model-loader.cpp`

The fixed-schema Android API 35 x86_64 manifest records source SHA-256
`b856b513340e9e86ab81e2d8d110fedd07b60f508e0e4f8513690150f8efd7e1` with
member/object SHA-256
`5282bd041d79ff2c64669a10c9812b874f6a3f1c5a7e49ae91a2c4a9dfecafea` in
`libllama.a` (manifest evidence `vcs-read/1027e83589444ceb9b68bb3b890c976a`).
The immutable source at revision `31424b7cf14604ca65a9195123da1413f31c4472`
matches the manifest hash (82,846 bytes; `mizu_fetch/e873b8d0141fbe9a97a583a3f360aca4c18f661913b992ea88a571404f3d7e40`,
`experiments/5b657bcb2eb84ebc8c191fac2a696a4a`). The normalized contribution
summary associates this member with archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and
records 571 nonzero contributions across `.bss`, `.data`, `.data.rel.ro`,
`.debug_abbrev`, `.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`,
`.eh_frame`, `.gcc_except_table`, `.rodata`, and `.text`
(`vcs-read/e4d49ccb959244f59a51eec9ba801daf`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The bounded case-insensitive scan for `copyright`, `license`, `licence`, `SPDX`,
`attribution`, and `redistribution` found no matches. The same-revision root
`LICENSE` remains separate from source-file evidence and does not establish
per-member notice applicability or legal clearance.

##### `src/llama-model.cpp`

The fixed-schema Android API 35 x86_64 manifest records source SHA-256
`9956da154d2a34fdb2ae627a4c70ef34f046b86c145039de754a7ad7a4b67667` with
member/object SHA-256
`abe9f1b278dd306edcbcbca255a1bd9c59d77603a7896bb89925037ceab5ca12` in
`libllama.a` (manifest evidence `vcs-read/1027e83589444ceb9b68bb3b890c976a`).
The immutable source at revision `31424b7cf14604ca65a9195123da1413f31c4472`
matches the manifest hash (197,576 bytes; `mizu_fetch/fcc49ad7caa6f81166144253dab6b8e1b889d68268f97d75e77d640274a346a9`,
`experiments/f16852b1dfdc4685b0ef0634bcf1e425`). The normalized contribution
summary associates this member with archive SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and
records 1,101 nonzero contributions across `.bss`, `.data.rel.ro`,
`.debug_abbrev`, `.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`,
`.eh_frame`, `.gcc_except_table`, `.init_array`, `.rodata`, and `.text`
(`vcs-read/e4d49ccb959244f59a51eec9ba801daf`). This is object/section-level
evidence, not proof of function retention or Kotoha runtime use.

The bounded case-insensitive scan for copyright/SPDX, license/licence,
notice/permission, author/attribution, based-on, derived/adapted-from,
contributor, Apache, all-rights-reserved, and redistribution terms found one
broad hit: an ordinary comment at line 2902, “choose long/short freq factors
based on the context size.” No copyright, SPDX, license/licence, notice/permission,
author/attribution, derived/adapted-from, contributor, Apache, all-rights-reserved,
or redistribution hit occurred. The same-revision
root `LICENSE` remains separate from source-file evidence and does not establish
per-member notice applicability or legal clearance.

##### `src/llama-vocab.cpp`

At upstream revision `31424b7cf14604ca65a9195123da1413f31c4472`, the
receipt-bound source fetch returned 208,197 bytes with SHA-256
`ac6fd43eca27c67a213a98e27b87e8ca1f26d8d82a63e79543a06ca64ef10a95`
(`mizu_fetch/ee6c2d9184b29953b4bd84c348c51a52a1b067f7eddd8338526cd13df38775ba`;
recomputed in `experiments/dbebbaa0e180455aa519ea353fd42e57`). The Android API 35
x86_64 source/member manifest for SHA
`b7b3508b3c21a5e69d37d95b24b85abec46647b9` records the same source hash and
object/member hash `1ea3e1f92a0afa4dd995d36f53ec762835727811229086acd4ce2b30872a3b57`
for `llama-vocab.cpp.o`, associated with `libllama.a` archive hash
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7`
(`vcs-read/982ceaeace804951b74cc31d38aca0b4`). The manifest explicitly scopes
source and member hashes to post-build/capture-time joins, not compiler-time or
link-time attestations; a thin archive records external object paths, not member
bytes.

The normalized contribution audit reports 290 nonzero contributions for this
member across `.bss`, `.data`, `.data.rel.ro`, `.debug_abbrev`, `.debug_info`,
`.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`, `.gcc_except_table`,
`.init_array`, `.rodata`, and `.text`, associated with the same archive hash
(`vcs-read/56be23bba49845cb8460848175620ef0`). This is section-contribution
evidence, not function retention or runtime use.

The bounded case-insensitive marker scan found no copyright/©, SPDX,
notice/permission/warranty, author/attribution/redistribution, Apache, or
all-rights-reserved hits. It found one license hit at line 244, whose comment
says “adapted from https://github.com/cmp-nct/ggllm.cpp [MIT License]”, and
seven derived/adapted/based-on/contributor hits at lines 244, 297, 306, 523,
1055, 3063 and 3251. The latter include the BPE source comment and generic
algorithm/token-text comments. No full permission or warranty text was found;
the comment is source attribution evidence, not a notice-applicability or legal
conclusion. Scan evidence: `experiments/dbebbaa0e180455aa519ea353fd42e57`.

##### `src/llama-mmap.cpp`

At upstream revision `31424b7cf14604ca65a9195123da1413f31c4472`, the
receipt-bound source fetch returned 30,403 bytes with SHA-256
`130601ff8c2b6e16668b70a1dca07cc09ae84328d91bbd5bd259aea5658103e7`
(`mizu_fetch/5177cbfb432db39faaa7c1f36885c380c90766173dd4e8f8e82b79b07d7a4bae`;
recomputed in `experiments/2546b90df42e42afacdec10efdce798f`). The Android API 35
x86_64 source/member manifest for SHA
`b7b3508b3c21a5e69d37d95b24b85abec46647b9` records the same source hash and
object/member hash `1bde47d8571a671b9a2dca6fe3567a9b225ec12ce3f2727471105eca54863dd8`
for `llama-mmap.cpp.o`, associated with `libllama.a` archive hash
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7`
(`vcs-read/982ceaeace804951b74cc31d38aca0b4`). The manifest scopes source and
member hashes to post-build/capture-time joins rather than compiler-time or
link-time attestations; the thin archive records external object paths, not
member bytes.

The normalized contribution audit reports 78 nonzero contributions for this
member across `.bss`, `.debug_abbrev`, `.debug_info`, `.debug_line`, `.debug_loc`,
`.debug_ranges`, `.eh_frame`, `.gcc_except_table`, `.rodata`, and `.text`, with
the same archive hash (`vcs-read/56be23bba49845cb8460848175620ef0`). This is
section-contribution evidence, not proof of function retention or runtime use.

The bounded case-insensitive scan found zero hits across its eight marker groups:
copyright/©, SPDX, license, notice/permission/warranty,
author/attribution/redistribution, derived/adapted/based-on/contributor, Apache,
and all-rights-reserved. Scan evidence:
`experiments/2546b90df42e42afacdec10efdce798f`. The bounded scan does not
establish complete provenance, notice applicability or legal clearance.

##### `src/llama-sampler.cpp`

At upstream revision `31424b7cf14604ca65a9195123da1413f31c4472`, the
receipt-bound source fetch returned 153,277 bytes with SHA-256
`6313214bf0a4146036f3d62846299cba4fa9804757c353140a04de52130cf496`
(`mizu_fetch/892e751acd6047dc237071c7094ff5935e12dee706c8c28b340d5671ede1d44f`;
recomputed in `experiments/60d237dcf02846b78b82c658c1f375ed`). The Android API 35
x86_64 source/member manifest for SHA
`b7b3508b3c21a5e69d37d95b24b85abec46647b9` records the same source hash and
object/member hash `8090fda258ef6b7d8e2210ffda5556d471f8ede0244d36294b07a6c759c87375`
for `llama-sampler.cpp.o`, associated with `libllama.a` archive hash
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7`
(`vcs-read/982ceaeace804951b74cc31d38aca0b4`). The manifest scopes source and
member hashes to post-build/capture-time joins rather than compiler-time or
link-time attestations; the thin archive records external object paths, not
member bytes.

The normalized contribution audit reports 120 nonzero contributions for this
member across `.bss`, `.data`, `.debug_abbrev`, `.debug_info`, `.debug_line`,
`.debug_loc`, `.debug_ranges`, `.eh_frame`, `.gcc_except_table`, and `.text`, with
the same archive hash (`vcs-read/56be23bba49845cb8460848175620ef0`). This is
section-contribution evidence, not proof of function retention or runtime use.

The bounded case-insensitive marker scan found zero copyright/©, SPDX, license,
notice/permission/warranty, Apache, or all-rights-reserved hits. Its
`author/attribution/redistribution` group matched lines 3336, 3400 and 3485;
its `derived/adapted/based-on/contributor` group matched lines 1941, 3485, 3569,
3751 and 3798 (line 3485 overlaps). Lines 3336 and 3400 say the code was
ported from Koboldcpp PR
`https://github.com/LostRuins/koboldcpp/pull/982` and name original author
`pi6am`. Lines 3485–3486 say a following implementation is adapted from a
public-domain implementation and link
`https://github.com/ivanyu/string-algorithms/blob/master/z_algorithm.py`; this is
source-comment evidence, not a legal classification or conclusion about
applicability.
Remaining matches are ordinary algorithm/token comments. Scan evidence:
`experiments/60d237dcf02846b78b82c658c1f375ed`; bounded line context:
`experiments/9bfcdad1c9b043f89358b66e20a67e2d`.

##### `src/llama-kv-cache-dsv4.cpp`

At upstream revision `31424b7cf14604ca65a9195123da1413f31c4472`, the
receipt-bound source fetch returned 85,465 bytes with SHA-256
`310cfd08c941315c0fa6571a1286ab8c4ac134716f048497f1e085bce64aa6ef`
(`mizu_fetch/b5a013be12d4edc7bb5600448f27220ee40fc06b7a919ad07fc3a930187244a1`;
recomputed in `experiments/198268bc2aa54ae29ea6f217bb9faf88`). The Android API 35
x86_64 source/member manifest records the same source SHA and object/member SHA
`7465918e31e2ddc7433d62cb8f574db039274f28223c6100a813f79a4f5ced7f` for
`llama-kv-cache-dsv4.cpp.o` (`vcs-read/229b6f3939e449b184e32935f5178fb5`). The
normalized contribution summary associates it with `libllama.a` SHA-256
`cbe214adfa35bd92442602d71164a6bf7723319de02b53571fdc17ab125120d7` and reports
295 nonzero contributions across `.bss`, `.data.rel.ro`, `.debug_abbrev`,
`.debug_info`, `.debug_line`, `.debug_loc`, `.debug_ranges`, `.eh_frame`,
`.gcc_except_table`, `.rodata`, and `.text`
(`vcs-read/308e39bd06964d22b42fcca0075978bf`). These are capture-time source/member
joins and section contributions, not compiler-time identity, function retention
or runtime-use evidence; the thin archive records external object paths, not
member bytes.

The bounded case-insensitive marker scan found zero copyright/©, SPDX, license,
notice/permission/warranty, author/attribution/redistribution, Apache, or
all-rights-reserved hits. Its only derived/adapted/based-on/contributor-group
match was line 1572, the ordinary comment “Compressed row metadata uses
block-derived positions. Keep shifting.” The marker scan establishes neither
complete provenance nor notice applicability or legal clearance
(`experiments/198268bc2aa54ae29ea6f217bb9faf88`).

### Planned user-accessible notice delivery

The app already registers its Unicode notice with Flutter's `LicenseRegistry` and
exposes the standard `LicensePage` from its existing `show-licenses` action;
`test/licenses_test.dart` checks that notice end to end. Once the applicable
engine/runtime notice set is established, package each complete required notice
as an offline app asset, register it by component through `LicenseRegistry`, and
reuse that in-app Licenses page. Extend the widget test to open each component
and compare its displayed complete text with the bundled source. This keeps
notices available without network access and uses Flutter's platform-standard
scrollable license surface rather than an external link or a separate custom
viewer. No new engine notice asset is added until its applicability and exact
text are established.

### Terms, provenance and notices

Scope: prospective Windows engine/helper and generated code, not current app
distribution. Models stay separately user-acquired. Unknown AND terms fail closed.
The complete selected MIT branches reviewed below grant unrestricted
use/copy/modify/merge/publish/distribute/sublicense/sell, require copyright and
permission notices in all copies/substantial portions, and include the full
AS-IS warranty/liability disclaimer, without additional restrictions/exceptions.
Retain each full original notice alongside ggml MIT for prospective distribution.

| Component / selected terms | Classification from available full evidence; required notice or missing evidence |
| --- | --- |
| Root `LICENSE`, MIT; copyright 2023–2026 The ggml authors | **permissive** from complete MIT text. SHA-256 `94f29bbed6a22c35b992c5c6ebf0e7c92f13b836b90f36f461c9cf2f0f1d010d`. Retain full text; this does not settle adaptations/data below. |
| YaRN in [`ggml/src/ggml-cpu/ops.cpp:6169–6208`](https://github.com/ggml-org/llama.cpp/blob/31424b7cf14604ca65a9195123da1413f31c4472/ggml/src/ggml-cpu/ops.cpp#L6169-L6208), declared MIT, copyright 2023 Jeffrey Quesnelle and Bowen Peng | **permissive MIT origin terms** from the complete reviewed YaRN license below. Retain `Copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng` and the full permission/warranty notice. Compared origin correction dim/range, linear ramp, log magnitude scaling, interpolation/extrapolation mix and cos/sin with pinned `ops.cpp:6164–6186` and `ggml.c:4528–4546`; not an identical whole-file translation. |
| BPE in [`src/llama-vocab.cpp:242–245`](https://github.com/ggml-org/llama.cpp/blob/31424b7cf14604ca65a9195123da1413f31c4472/src/llama-vocab.cpp#L242-L245), declared MIT, adapted from `cmp-nct/ggllm.cpp` | **permissive MIT origin terms** from the complete reviewed ggllm license below. Retain both copyright lines: `Copyright (c) 2023 https://github.com/cmp-nct`; `This project includes work that is Copyright (c) 2023 by Georgi Gerganov`. Retain the full permission/warranty notice. Origin `libfalcon.cpp:2590–2620,2622–2752,2755–2776` matches the rank/left tie-break, symbol merge/outdated-bigram check and linked neighbors in pinned `llama-vocab.cpp:265–279,741–771,827–850`; later regex/tokenizer extensions remain unresolved. |
| Z-algorithm in `src/llama-sampler.cpp:3485–3539`, attributed to Ivan Yurchenko | **public-domain**, selected Unlicense: complete origin terms dedicate all copyright to the public domain in perpetuity for public benefit and permit anyone to copy/modify/publish/use/compile/sell/distribute source or binary for any commercial/noncommercial purpose, by any means, with full AS-IS warranty/liability disclaimer and no added conditions. No legal notice-retention requirement; project notice policy will retain the complete text and existing attribution. Origin `z_algorithm.py` matches the lt/rt Z-box bounds and inside/outside cases, adapted for reversed tokens and range limits, not an identical whole file. |
| Arm-origin `ggml_v_expf` adaptation in `ggml/src/ggml-cpu/vec.h:1320–1348` (SSE2 branch at 1306/1316) | **License/notice applicability unresolved; the earlier MIT-only selection is not established by current provenance.** The candidate 1,699-byte SSE2 block (SHA-256 `673b877664a4c8cd40ac7bf4b89d025b0ef3e2952adce27d58c4060a3bf52e25`) is byte-identical to the block added in llama.cpp patch `934266c0e0b2aa9781fdba2deb112c161ff038a9`, whose message attributes the vector expf to llamafile. A GitHub Gist snapshot (revision `399ff63ea7f37ae8d26f5d8a3f3fb0446584455d`, recorded 2024-05-22) includes [`v_expf_x86.cc`](https://gist.githubusercontent.com/jart/5f5bddd513e338da70b0a81b62f9a116/raw/1839c343f43a8ae1474cad35cee825c8ea2b78ca/v_expf_x86.cc), 12,260 bytes (SHA-256 `369097ffd58dc5bc9667939cef421530a60308724fa9e409516999eedf6f844d`; API receipt `ccdcc7516c87607523a28894bdd1e31b7735e2eb63dc589ded994cb6ca8c6fd0`). Its comments say “based on arm limited optimized routine” and “written by justine tunney for llamafile.” The `v_expf_sse2` function text from declaration through closing brace is 1,900 bytes (SHA-256 `c4c5b2fd8fa3e60e4a9b562f657d2a986eb2b100730b7a27f66606bce87855f3`), distinct from the candidate 1,699-byte block/hash; this supports an author/algorithm lead, not byte-level proof of the patch source (bounded extraction `experiments/52b23b244f6d49bab3630437dc7aacd2`). This C++ file has no explicit license identifier; the same Gist's separate glibc `libmvec_expf_avx2.S` LGPL-2.1-or-later header does not establish its terms. Arm `math/v_expf.c` at `10d373fddfb993c618f5b62efd3e0cfd620f9f76` declares `MIT OR Apache-2.0 WITH LLVM-exception`; llamafile `v_expf.c` at `e2b3cb2cccdfa44e665eaf51e1740c6b3820c2cf` is guarded by `__aarch64__`, includes `<arm_neon.h>`, and retains Arm copyright and an Apache header; this AArch64/NEON file does not establish terms for the separate x86 Gist function. The earlier Arm comparison records the copyright lines `Copyright (c) 1999-2022, Arm Limited.` and `Copyright (c) 2019-2023, Arm Limited.`; keep these as source notices, not as a final applicability determination. Matching coefficients, rounding shift, range reduction, exponent construction and scaling bounds are algorithmic fingerprints, not byte-level derivation. These records establish immediate patch lineage and candidate terms, not exact derivation or which terms/notices apply to all adapted code; retain the source notices pending reconciliation. **Build selection and retention remain unverified**: the Windows MSVC witness reported `selected_branch=none` (`vcs-read/74ca0877a4954c22a5b0e5f438b3a20b`); latest Native publication `5e7b8bcc5e633cdfffa1a44fe3bd8c18561016b3b237c05de9f0be1372a08486` / SHA `dd1ca616313692ae9df3acf1da9760b75d26364f` had Android run `146127388783` fail (receipt-pinned status `vcs-read/143a34e81cdb40ac8de48e360da1214b`), and complete artifact inventory `vcs-read/d81b5fc861ed4a8088695877c7f9f69f` contains no Android fixed-schema branch report. Android branch selection and function retention therefore remain unknown. |
| Generated `src/unicode-data.cpp` and generator `scripts/gen-unicode-data.py` | **Reference-data terms permissive; selected redistribution/provenance closure open.** All eight numeric tables are semantically matched to immutable Unicode 16.0/15.1 audit references below, not byte-identically regenerated. The generator mixes moving UCD `latest/ucd/UnicodeData.txt` and Python `unicodedata`; original production-host inputs and exact historical generator/Python provenance remain unverified. The existing `Unicode Bidi Data` registry/test covers only Kotoha's distinct UCD 17 bidi projection, not these tables. Any future engine redistribution needs a separate `Unicode Engine Data` entry with the full Unicode License V3 notice and applicable copyright line(s); the selected historical source line(s) remain unresolved, so no engine entry is added while adoption is disabled. |

PR #30390 head `c8ff8f205f0dd0e9cb96273fd61b106da4773e8c` has nine completed GitHub Actions runs (one skipped; run inventory `mizu_fetch/71d2b5cba94b158dc10c90c0d5960161a373446b138f59967f8c09fe79e50535`, parsed list `experiments/e5de701ac83b42efba58a78397ac091e`). All nine run-scoped artifact queries returned `total_count: 0` (common response SHA-256 `244563f989470892c537c9a4622920af0d228ee4528f7d00c64a06d6cd95856c`; the CPU-run response is `mizu_fetch/4309e6b4b0b75752f9d0c19ba93b3138e2f7316adec3e69a0cfce035aaaddbcc`). The inspected `build-cpu.yml`, reusable `build-cmake-pkg.yml`, `server.yml`, Python type-check/lint and code-style workflow definitions contain no explicit generator invocation (`mizu_fetch/b771841fb4b7386e2ec06e6a744947ed22b326f67b886f5f5c0b524e9497bb51`, `mizu_fetch/b94b3200e60b338caf2e66ea2d5c61bbf47fd75250f42ff153f084d1d815e1bc`, `mizu_fetch/71e5bacc6967d853ab0acf098d60211747e9588a76c19e9bc45b277b98e30530`, `mizu_fetch/ea3d57c88c49d4cd45aea79ccb56ea25e33d9868675145d1009257ea55c7b12b`, `mizu_fetch/ba90e0b069ff38354b1bd053d29771476e9275f24fadfe3ed06e484f36be7636`, `mizu_fetch/a0e43c077800c78b9cf0c68149686de8069b3f8fa4511ca3ceea4043a835685a`). The exact PR commit API lists three unsigned commits: `2e326a2` adds NFC normalization, followed by bot/linter cleanup and removal of `test_nfc_tokenizer`; none records generator mode, a UCD response/digest, or Python runtime (`mizu_fetch/a56a6cd2aa7d968a5112a46e9bc581eccc8f2a26730c754af590ab2f251526d2`, `experiments/1526d791b5f24797abd1d6dbeffc755e`). The public CPU-job page requires sign-in to view logs and the API log endpoint returned HTTP 403, so indirect test subprocesses are not excluded (`mizu_fetch/2125f4ac52b4e2cf05cde1de28725f1fee1135d23b34ac58461c214b04efae80`). These inspected records provide no output-bound generator invocation or raw UCD/Python input; this is absence in inspected records, not evidence that generation never occurred.

**Unicode audit references and equivalence.**
[Audit fixture manifest](../fixtures/engine_unicode/fixtures.json) pins five inputs'
immutable URLs, SHA-256 hashes and byte sizes at official `unicode-org/unicodetools`
commit `addf0c992050b10a0bfe8647f90fcc8fdbfe71fc`, tag `final-16.0-20240912`:
Unicode 16 data under `unicodetools/data/ucd/dev`, 15.1 under `ucd/15.1.0`,
and root `LICENSE`. The revision's [README](https://raw.githubusercontent.com/unicode-org/unicodetools/addf0c992050b10a0bfe8647f90fcc8fdbfe71fc/README.md) says contents use `LICENSE` but explicitly warns
against production use of this repository's data and points to unicode.org.
These are **audit references, not replacement product data**.

A complete public copy of Unicode 16.0 `UnicodeData.txt` is pinned in
[Elixir commit `13d3cc0a`](https://github.com/elixir-lang/elixir/commit/13d3cc0a3f0da7b58cfddeb6c2901bcf7f489118),
whose update instructions say to copy the original versioned UCD file. The exact
commit's contents API identifies `lib/elixir/unicode/UnicodeData.txt` as 2,175,362
bytes, Git blob `64258a37395359c2f8875fdf3432817c1c459c31`
(`mizu_fetch/c79cf11bba2cdaa1ced70de4cb0f990c7cb25b5442fa19e6327b251396ad6b98`,
`mizu_fetch/7313c88616dec5453ec8d4d45cc66975001c4dcb82206637e106b8d66ab660f1`).
This is the same blob and size listed for the official unicodetools audit reference
at commit `addf0c992050b10a0bfe8647f90fcc8fdbfe71fc` (`mizu_fetch/21672eb7a42e1cf4e028ca10a6a7c6da5def46be27cf0640dd8c2a4c8b543ec9`);
the commit patch independently shows that blob prefix (`mizu_fetch/53fb9e8247592227757e3fd02f90c39957d4d27ad639bee631acf98ee639ce74`,
`experiments/ea9adceb494f49e4ad6573cedd0c9518`). The fixture manifest and pinned
turbohtml generator both record SHA-256
`ff58e5823bd095166564a006e47d111130813dcf8bf234ef79fa51a870edb48f` for this
Unicode 16 source. The full public copy is therefore bound by Git blob identity and
independent SHA-256 references, but the 2,175,362-byte body exceeds the configured
fetch limit, so its SHA-256 was not recomputed locally. This pins an obtainable
versioned source copy; it cannot establish that llama.cpp's unversioned `latest`
fetch received those bytes.

A reviewed strict comparison parsed the complete selected 288,635-byte C++ file
(hash below) and semantically reconstructed all eight numeric initializers:
- Unicode 16: canonical CCC 934, raw decomposition 2,081, composition 961
  (excluding 1,120 `Full_Composition_Exclusion` entries); whitespace exactly 25
  entries, independently matched to 16 `PropList.txt`.
- Unicode 15.1: aggregate flags over all 1,114,112 code points, lowercase 1,433,
  uppercase 1,450, first-codepoint NFD 13,233; exact ordered compressed flags
  2,273 rows including terminal sentinel, NFD 1,828 including initial dummy sentinel.

The pinned `src/unicode-data.cpp` records at line 7035 `Canonical normalization
tables: Unicode 16.0.0`; its pinned generator derives that marker from Python's
`unicodedata.unidata_version`. The generator SHA-256 is
`a3ac72675619833115058e33a03d0102205fb3b7c4e8e6d79e18ff2ec86dba55`. Its
`unicode_data_iter` reads category field 3 and the simple lowercase/uppercase
fields of the fetched `UnicodeData.txt`; `normalization_tables` alone uses
`unicodedata`. The marker cannot label category/case data, and the original
`latest` response bytes and historical interpreter remain unknown.

Upstream history narrows the table change but does not preserve its producer
inputs. The selected table hash `5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`
is identical at pinned llama.cpp commit
`31424b7cf14604ca65a9195123da1413f31c4472` and NFC merge commit
`10da8c463f735c7eaff904c6474e6cf38dccbe83` (PR #30390, 2026-10-14; fetches
`mizu_fetch/2cc3f8f06accfbd18d98dceddc5f4568d458c85866d06277a1803a8b661e2b05`,
`mizu_fetch/676c9f9f14ae62b9038a08dec5ec274554c96e68f690d7020ce5fdbb6f7a6e15`,
`mizu_fetch/9b4b1e76269533284fba77625dc420c81e5d10fb5c65ddf895704941bf85c19d`);
the merge adds 3,985 lines to `src/unicode-data.cpp` and changes the generator
(`mizu_fetch/8f74d82bee4949a9f28fe91d3db6a246458005f5dc6820abfa790a67b15783f6`).
Its parent `eca5458ce0340eeac234619d425ba04cfd1c9cc2` has the prior table hash
`95170cd1c105a5b41a1b2dce73b0fae8ce8011ef7897600828bb2babe8b26e5d` and
prior generator hash `1263a483de7fc2b00e4a04a6dd9ef8fe7029f208aa692365b63d43551a7808e5`
(`mizu_fetch/878ec4ffa63452ecf14ce9c4ca51744902c995971f18feef9686f13560da80a0`,
`mizu_fetch/6c15a81d53a351060702e2e48793821d3a893599e8e04bfcff9bf6048c907e22`).
The PR adds a `--normalization-only` mode that avoids the UCD network download
and builds canonical tables from `unicodedata`, but no retained command or
execution record establishes which generator mode produced the merged source.
The PR description and its automated review discuss generated tables and
cross-checks against UCD data, but provide no versioned `UnicodeData.txt`
response, Python runtime/build identity, generator invocation, or input digests
(`mizu_fetch/9b4b1e76269533284fba77625dc420c81e5d10fb5c65ddf895704941bf85c19d`,
`mizu_fetch/8f74d82bee4949a9f28fe91d3db6a246458005f5dc6820abfa790a67b15783f6`,
`mizu_fetch/c5fb4409e3a9cd47ccaf56dd16c518b26ecb49ccffe9ea781e24133512a4b6b7`).
This history identifies the table's exact Git source revision and a normalization
data version marker, not immutable full-generation inputs or exact notice
applicability.

A version-compatible Python source candidate exists, but is not producer evidence.
The immutable CPython 3.14.0 release commit
`ebf955df7a89ed0c7968f79faec1de49f61ed7cb` declares `UNIDATA_VERSION = "16.0.0"`
in `Tools/unicode/makeunicodedata.py`; CPython 3.13.0 commit
`60403a5409ff2c3f3b07dd2ca91a7a3e096839c7` declares `15.1.0`. Their pinned raw
generator hashes are respectively
`b48c83468d646a398278e1ea732a5c1290144daba55a846cd9fe84737ab15d4c` and
`713d1eeebbb6f7984890cfaa61878c9ba03c6462676084536e1508d469ee8585`
(`mizu_fetch/58aa94feb2a12f5d640257f6484b3d518d3bfa4f1143f9e3019060f3137e6ffe`,
`mizu_fetch/54ed412eb046ef8dd5398f0e6bee7dd3a011fcdddf3d9de5addb2d9225e717cf`,
`mizu_fetch/65f15e42ac05f66f4ef109ca9bfabcbf2a179be625b50f5a51bc26b78c4f9c29`,
`mizu_fetch/114ccc48d7310fa87cc177f965c6e0c6036426bba41970cbac7360c81041350e`).
CPython 3.14 is therefore compatible with the selected marker at the Unicode
version level, while the upstream 3.13.0 release is not; neither fact identifies
the interpreter that produced the llama.cpp tables or the binary/runtime build.
The candidate generator scripts also do not bind the historical `unicodedata`
implementation or the exact data files used in the selected run.

Two independent pinned table comparisons reinforce that split. The generator at
[tox-dev/turbohtml commit `37cf021b`](https://github.com/tox-dev/turbohtml/blob/37cf021b318bd9bc07c952e608aa407acc767c21/tools/generate_idna.py)
pins official Unicode 16.0 `UnicodeData.txt` and `DerivedNormalizationProps.txt`
hashes `ff58e5823bd095166564a006e47d111130813dcf8bf234ef79fa51a870edb48f` and
`4d4c03892dea9146d674b686e495df2d55a28d071ac474041d73518f887abddc`; its
committed [generated header](https://github.com/tox-dev/turbohtml/blob/37cf021b318bd9bc07c952e608aa407acc767c21/src/turbohtml/_c/data/idna_table.h)
declares Unicode 16.0. After expanding the selected immediate decompositions to
recursive NFD, its CCC (934 rows), full decomposition (2,081) and composition
(961) tables match that header exactly (experiments
`experiments/12f6509ab1c54850b488bb7704ca7b30`,
`experiments/c7532bccd9c24e51ad3f14503318a3b7`). This corroborates normalization
table content only, not llama.cpp's actual inputs, retrieval history or notice
applicability.

A separate [hegeldev/hegel commit `666e2db4`](https://github.com/hegeldev/hegel/tree/666e2db41e00e62bef3bc0e57cc3e86447b80d51/libhegel/src/unicodedata)
contains Unicode 17 category/case tables and deltas for 16.0 and 15.1. Applying
those deltas and llama.cpp's category-to-flag projection exactly reproduces the
selected 15.1 flags (2,273 runs; SHA-256
`a22ff9b68273a078e39018738ebf47f8d009d77ede58218ea140b46495019f47`) and the
selected lowercase map (1,433 entries; SHA-256
`9c194d67a570656df4baba4ab72b80eafcbf3f2f4ff4594de9b908f48e6430ed`). The
reconstructed 16.0 flags instead differ at 5,185 code points across 64 intervals,
including U+0897, U+1C89–U+1C8A and U+105C0–U+105F3, which the comparator assigns
but the selected table marks undefined (`experiments/2215a33895a24af2ba6f2abf88642180`,
`experiments/7b48f3cfe78c4312b29dd8ad02d0eb21`). This supports an older category
projection, not a historical-input claim; the comparator's older inputs have no
byte-hash pins. Its CPython-style uppercase map is not directly comparable: it
uses the first code point of unconditional `SpecialCasing` mappings, whereas the
llama.cpp generator reads only simple `UnicodeData.txt` fields (selected 1,450
entries versus comparator 1,525; `experiments/ec3004af3efe4c37acda3da45a845625`).
That mismatch does not establish the selected uppercase source version.

The legacy flags differ from Unicode 16 at 5,185 code points; each case map lacks
27 keys and NFD lacks 20. The normalization marker therefore cannot label the whole file.
Different generator/output containers mean semantic equality, **not** byte-identical
full regeneration, original generation history or supported-tokenization correctness.

Complete root `LICENSE` (2,033 bytes; pinned in manifest) is **permissive Unicode-3.0**,
`Copyright © 2001-2024 Unicode, Inc.`: unrestricted use/copy/modify/merge/publish/distribute/sell
and permission for recipients; retain copyright/permission in copies **or** associated
docs; full AS-IS warranty/liability disclaimer; no holder-name advertising/promotion
without prior written authorization. Reviewed ancestor listings also found
[`unicodetools/license.html`](https://raw.githubusercontent.com/unicode-org/unicodetools/addf0c992050b10a0bfe8647f90fcc8fdbfe71fc/unicodetools/license.html), complete permissive ICU4J 1.3.1+ terms, © 1995–2002 IBM
and others, SHA-256 `eccd9d05b25e26a29b6b868c777b73b1c6399ca318d857e606c2e06a90527f4c`:
retain copyright/permission in copies **and** supporting docs, full AS-IS/nonendorsement.
This is not an OR alternative for UnicodeData or evidence of an ICU4J dependency;
ancestor-notice applicability remains open, not presumed overridden. The app
already bundles full Unicode License V3 text in `assets/licenses/Unicode-3.0.txt`
(SHA-256 `e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96`)
and registers it in `lib/main.dart:18–19` as `Unicode Bidi Data`. The
`test/licenses_test.dart` check verifies that exact Unicode License V3 text is
visible under the LicenseRegistry package label `Unicode Bidi Data`; this
maps the notice to Kotoha's own UCD 17 bidi projection only. It does not map the
notice to the candidate engine's distinct `src/unicode-data.cpp`. A byte
comparison of that 1,995-byte app asset (SHA-256
`e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96`) with the
2,033-byte Unicode 16 audit-reference `LICENSE` (SHA-256
`fe5c62b543e287981db198f2acfa0ca732d12591a1024536dc8fd85dacd77104`; fixture
manifest above) found line-identical license clauses after removing the
copyright and SPDX lines, apart from one trailing blank line. The copyright
lines differ: the app asset says `1991-2026`, while that pinned release notice
says `2001-2024` and carries `SPDX-License-Identifier: Unicode-3.0`. This
confirms shared Unicode License V3 terms but not the exact historical notice
required for the selected engine data or a registry mapping to that component;
no engine notice entry is added while adoption is disabled. At the pinned llama.cpp
candidate commit `31424b7cf14604ca65a9195123da1413f31c4472`, the raw
`src/unicode-data.cpp` bytes have SHA-256
`5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29`, matching
the probe's complete captured-file digest (`mizu_fetch/a464806fbbd988657e9b99099bd32753f70bf0d706d43f7c14c0f50faca85a85`).
The pinned `scripts/gen-unicode-data.py` bytes hash to
`a3ac72675619833115058e33a03d0102205fb3b7c4e8e6d79e18ff2ec86dba55`
(`mizu_fetch/c31c48a63c021f1d6e1ed657e92b796fe3feb2fbb7c92abf9cb6e17fc09c9826`).
This binds the captured table to identical candidate-source bytes and identifies
a generator at the same commit; it does not establish that those bytes were the
historical compiler inputs or producer. The generator uses the invoking Python
`unicodedata` tables and, on the full path, fetches unversioned UCD `latest`.
CPython's upstream provider notice supports conservatively carrying Unicode
License V3 for UCD-derived tables, including normalization, but does not bind
this output to the producer's Python/UCD inputs or exact historical notice and
copyright year. No product notice change is warranted while engine adoption is
disabled. Before adoption, bind the selected table to its producer inputs and
map the applicable full notice to that engine component in the user-accessible
license action, with a test; do not claim current coverage before then.

**Additional provider notice evidence.** CPython issue #154493 and merged PR #154651
state that an extract of the Unicode Character Database, converted to an internal
format and used by `unicodedata` and `str`, is distributed under Unicode License V3;
the merged `Doc/license.rst` patch reproduces its full notice
(`mizu_fetch/1c01bee1bc8dcaf401f526e7431788412d5bef3f7860a98e6a781a89ed81e6aa`,
`mizu_fetch/08069f3c862fdaa3f4d4cb563b475a9c10211b27f2006922237c9c3dd131e74e`,
merge commit `751707414cc7d2a7a7f0fa7552fa02c963d6a902`). CPython member
Marc-André Lemburg commented that Unicode License V3 applies to current Python UCD
versions and recommended documenting the extracted data (`mizu_fetch/bc2fcebfaee76b8fe62ff6fdeacfc98889dae1394574c102fbbbb44df1574682`).
The PR author disclaimed legal expertise and chose inclusion as the cautious course
(`mizu_fetch/7a67d4a730671efb6951098f074f44f8a3ee637b41982615bdfad38a06ce2545`).
The notice was also backported to CPython 3.14 and 3.13
(PRs #154693 and #154696; `mizu_fetch/8a4b1c455578b30222b38f7cb811f8bc1ff00cb42e9056cd14b6be481a3fde2b`,
`mizu_fetch/99ffd14f5236112fb5863e4d78517d5790ff1a87d756cc086c97571817798356`).
At CPython commit `751707414cc7d2a7a7f0fa7552fa02c963d6a902`,
`Doc/license.rst` explicitly covers an extract of the UCD converted to an internal
format for `unicodedata` and `str`; its full Unicode License V3 block uses copyright
`1991-2026` (`mizu_fetch/210e042e8ccae90604bac7aa7319177723b20caa505fcdec4becc61dda08c060`,
`experiments/2c2fe1a2237a4d9f94e25fd57b2d1d72`). Removing documentation indentation,
that notice is byte-identical to Kotoha's bundled license asset (SHA-256
`e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96`;
`experiments/16b944eb77194cd5b32af0a60ead1c8c`). This confirms the Unicode V3
text and current provider treatment, not the historical copyright line for the
selected engine tables. Kotoha's registry/test still binds the asset only to
`Unicode Bidi Data`; no engine-specific registration exists.

This upstream provider treatment supports the conservative decision to carry the full
Unicode License V3 notice for UCD-derived tables, including the normalization data
stored here, rather than assuming conversion to C++ removes notice obligations. It
does not prove this blob's production input, exact UCD version, Python build, or
historical notice text; use the exact release notice once provenance is established.

The separate `.github/workflows/unicode-replay.yml` experiment requests exact CPython
3.14.0, asserts its Unicode database is 16.0.0, verifies the pinned generator/table
hashes, and byte-compares only the `--normalization-only` output against the selected
source suffix. That path uses runtime `unicodedata` and exits before UCD download; it
does not exercise full generation or bind the historical producer inputs/runtime.
Its eventual result is reproducibility evidence only; no run is available yet.

**YaRN source-history bracket.** The llama.cpp PR #2268 merge commit
[`898aeca90a9bb992f506234cf3b8b7f7fa28a1df`](https://github.com/ggml-org/llama.cpp/commit/898aeca90a9bb992f506234cf3b8b7f7fa28a1df)
(2023-11-01) explicitly attributes the implementation to
`jquesnelle/yarn/scaled_rope/LlamaYaRNScaledRotaryEmbedding.py` and states MIT
plus `Copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng`. GitHub's path
history through the later `jquesnelle/yarn` commit
`995db5b575e75230b3384d658f8b944c9662f775` (2024-04-17) returns only the
source-file introduction commit `a18e54988639030e706f6ff9db224cf74e08a65a`
(2023-08-31; `mizu_fetch/2cab7b6ef3571d5321b43c12c7093a681f37c6f08c1cd0478506ed5daffbc3df`).
Contents at both revisions report the same source blob
`f4b82cb37b3584cb0f878ab453815e27e946925d`, 4,339 bytes
(`mizu_fetch/953d24fac8f28d5469d9f194db90abccca65ee82832836d05405ece3f28c6319`,
`mizu_fetch/409867dee4178c24bc0494a723e3244cb6ccb9e95aba647a7324263d46b6dbd9`);
the full MIT license at both reports the same blob
`bf8c87304a63657d159dabdf69d029d035c6b639`, 1,088 bytes
(`mizu_fetch/b164f210538e1256e5a0cd341cb2efba5e68b57777fb79941c4d7f0a5cf323d0`,
`mizu_fetch/fed413cb5eba86a431efcf7c3353f7c026faacb31437328c9d24baa55adf6fad`).
This brackets the merge date with unchanged public source and notice bytes and
materially strengthens the attribution mapping. The PR still points to a
mutable repository path rather than recording an external commit/blob or the
integrator's retrieval; treat that as the remaining direct-binding limitation,
not as grounds to demand an unavailable producer attestation.

Reviewed immutable origin evidence (not proof of the exact historical adaptation
revision):

| Origin file | SHA-256 |
| --- | --- |
| [YaRN LICENSE at 995db5b575e75230b3384d658f8b944c9662f775](https://raw.githubusercontent.com/jquesnelle/yarn/995db5b575e75230b3384d658f8b944c9662f775/LICENSE) | `c3ec00ded224ebaaa673373961babc2d79f3081914897f3325cb7927a76234c1` |
| [YaRN scaled_rope/LlamaYaRNScaledRotaryEmbedding.py at the same revision](https://raw.githubusercontent.com/jquesnelle/yarn/995db5b575e75230b3384d658f8b944c9662f775/scaled_rope/LlamaYaRNScaledRotaryEmbedding.py) | `fa097066e5792239ff4375dd84ed65d6c01bce8a2b6f1083dd4504151210a4af` |
| [ggllm LICENSE at 0dc65eb735f90f82143ead9dedb66e73fa25d114](https://raw.githubusercontent.com/cmp-nct/ggllm.cpp/0dc65eb735f90f82143ead9dedb66e73fa25d114/LICENSE) | `03871befb92d000a22dd5d5fe89381afe4ae461a219d2d4f79912dfdb5e56a23` |
| [ggllm libfalcon.cpp at the same revision](https://raw.githubusercontent.com/cmp-nct/ggllm.cpp/0dc65eb735f90f82143ead9dedb66e73fa25d114/libfalcon.cpp) | `eb8c6af6bbfcba7b217abde03d42c2da6fc4cb867481b1d93d50af8843e9597a` |
| [string-algorithms LICENSE at 70a15fdbb1705250891479b0f3f52ca2afffd48b](https://raw.githubusercontent.com/ivanyu/string-algorithms/70a15fdbb1705250891479b0f3f52ca2afffd48b/LICENSE) | `7e12e5df4bae12cb21581ba157ced20e1986a0508dd10d0e8a4ab9a4cf94e85c` |
| [string-algorithms z_algorithm.py at the same revision](https://raw.githubusercontent.com/ivanyu/string-algorithms/70a15fdbb1705250891479b0f3f52ca2afffd48b/z_algorithm.py) | `b67658546b153e0fe7eec1abf43b6ed1e5680966fd9b6d2f9254d60977d58f2c` |
| [optimized-routines LICENSE at 7999fd9f7ed482dc663befc16f56321344c0de1d](https://raw.githubusercontent.com/ARM-software/optimized-routines/7999fd9f7ed482dc663befc16f56321344c0de1d/LICENSE) | `650afbf29f214451e02241adc42534e82c9d6ae2b38e2444b92b5a1ffcaf9346` |
| [optimized-routines math/aarch64/v_expf.c at the same revision](https://raw.githubusercontent.com/ARM-software/optimized-routines/7999fd9f7ed482dc663befc16f56321344c0de1d/math/aarch64/v_expf.c) | `ee23ed7c8589559bf875e14ff46127d0dbf707fea6e35f414d00dcace7471ada` |

For the four algorithm origins above, complete terms, relevant routines and
directory listings were reviewed; no additional applicable notices were found. `libfalcon.cpp` declares MIT;
`v_expf.c` declares the dual terms above. The Arm origin is a matching preexisting
2023-06-15 revision, not a proven historical adaptation revision. These comparisons
settle origin terms, not later tokenizer extensions, exact historical provenance
or selected binary applicability. Root MIT does not replace origin notices;
all other closure and user-accessible notice-delivery gates remain open.

Immutable evidence for these intrinsic declarations is the source commit/archive
above, not the moving URLs in comments. Relevant file SHA-256 values:

| Archive-relative path | SHA-256 |
| --- | --- |
| `ggml/src/ggml-cpu/ops.cpp` | `071c64257e4b625abd22e7c4670290d8477e220c8e684871b8d9c16abf867a73` |
| `ggml/src/ggml-cpu/vec.h` | `6afaaa70b626987e15dc37594e434a0cec28437b02391e8f72367239654ec768` |
| `src/llama-vocab.cpp` | `ac6fd43eca27c67a213a98e27b87e8ca1f26d8d82a63e79543a06ca64ef10a95` |
| `src/llama-sampler.cpp` | `6313214bf0a4146036f3d62846299cba4fa9804757c353140a04de52130cf496` |
| `src/unicode-data.cpp` | `5c80b44db0958e673a1940e2a602a5eea2725916ff67bbaeb48ecc7634f84f29` |
| `scripts/gen-unicode-data.py` | `a3ac72675619833115058e33a03d0102205fb3b7c4e8e6d79e18ff2ec86dba55` |

### Android selected runtime and delivery gate

The configured Android probe is an API 35 x86_64 developer-feasibility target:
`engine-probe.yml` pins `ENGINE_ABI=x86_64`, NDK `28.2.13676358`, and the matching
x86_64 system image; `android_ci.sh` validates those settings and builds the
standalone `llama-simple` target with `ANDROID_STL=c++_static`. This establishes
only the probe configuration, not a product/release ABI selection or an
app-integrated engine runtime. Do not transfer its x86_64 emulator, linkage, or
license evidence to `arm64-v8a` or a shipping path; Android product ABI selection
and that path’s runtime/dependency closure remain open adoption gates.

A review of the shipping product's configured build/link inputs (current source)
finds no engine integration to close. `android/app/build.gradle.kts` declares only
the stock Flutter Android plugin with default `compileSdk`/`ndkVersion`/`minSdk`/
`targetSdk`, no `externalNativeBuild`/CMake, no `abiFilters`, and no `jniLibs`;
there are no `*.so` files anywhere under `android/`. `pubspec.yaml` has no engine
or inference runtime dependency (only `ffi`, `win32`, `crypto`, `file_selector*`,
`path_provider`, Flutter SDK packages). The app's only `dart:ffi` loads are OS
libraries in `text_document_exporter.dart` and `windows_protected_key_store.dart`
(`mkdtemp`/`chmod`/`statx`/ACL and `advapi32.dll`/`kernel32.dll`), none loading a
llama/ggml library; the native engine build in `engine-probe.yml` is explicitly a
standalone target “not linked to Flutter,” with summaries retained for developer
review only. The model path is metadata-only: `lib/model_terms_import.dart` states
the increment “has no runtime or weight-file reader,” “acceptance never enables
an engine,” and “No weight file is read,” and `AndroidPackageReader` in
`lib/model_package_android.dart` reads only manifest/terms metadata under a
temporary SAF grant. Therefore no product ABI, no app-integrated engine runtime,
and no shipping engine link exist in the current product from which a product
ABI/runtime closure could be established; the only configured engine ABI (x86_64)
belongs to the separate developer-feasibility job. This is current product-scope
evidence, not proof about any future or hypothetical shipping build. Android
product ABI selection, app-integrated runtime closure, source provenance,
notices, redistribution and adoption all remain disabled and unresolved.

The earlier Android API 35 x86_64 probe underlying this detailed archive
inventory is publication
`877c08b7a0817c402ed2d56448330286b37cfe1b0f5cbcbce4582c847b8309d0` / SHA
`e3f995dfd0ce10bfd53dee28b7da7d4b1330d292`; its Android check passed in run
`42548704285` (job `128939244180`; status `vcs-read/f495e27f1c2a4884afdf58455436fca0`).
The exact link-map-bound archive manifest (`vcs-read/ab145b556d3e4abaa2e551e60a97ba7d`,
5,685 bytes, SHA-256 `0b7ad33714a4b1b52f822a7b21c6775494631739030dc625531ba796efade9ce`)
records four selected NDK archives: compiler-rt builtins (303,678 bytes;
SHA-256 `82419d3e4735288342b2042c7418c3f49e352a721f43ce3966918a835580326a`),
libunwind (94,182 bytes; SHA-256
`a1d9a8a7242c22c32c1ce57108f2c4f6687f4af5c0526b207e394f2099e8482a`),
`libc++_static.a` (14,336,094 bytes; SHA-256
`893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`), and
`libc++abi.a` (2,792,306 bytes; SHA-256
`11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c`). It
records 47 archive-member entries across
those four archives and binds a 4,660,773-byte link map at SHA-256
`2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`.

The sanitized member-debug report (`vcs-read/5e158fb631aa4089bb1ec8bf305187ad`,
307,918 bytes) and capture summary (`vcs-read/fca9de84bf764cff86fac376315c6b7c`)
report compile units and line tables for all 26 selected `libc++_static.a`
members, 1,506 line-table file entries and zero file MD5 checksums. Component-
relative paths such as `libcxx/src/algorithm.cpp` and the reduced producer
`clang version 19.0.1` are source-location/build clues, not source-byte identity.
Raw archive-member objects and raw DWARF are not retained. The 4,660,773-byte map
was not assembled and independently re-hashed in this audit.

A later exact Android job `132475334683` on publication
`da4733351ee49213bcf2feb138269307f1d4e09500f82e661d8e234125e1e4e9` / SHA
`3fd4414d1434d07a5525a8774e4bfdf31bc4eff5` stopped in `android_ci.sh`
configuration validation before cross-build or capture: the script referenced
an unused `ENGINE_NDK_ABI_MEMBER_MAX_BYTES` setting absent from the workflow
(`vcs-read/b7096e9797bc47118674fb8de3c13405`). No updated four-archive,
47-member DWARF report was produced. The obsolete ABI-specific checks were
removed locally; at that point hosted recapture and source/object provenance
remained pending. The later exact
parser/capture pass summarized at the beginning has since completed and closes
only that feasibility step, not source-byte or notice provenance.

An earlier contribution artifact (`vcs-read/c017d0011315425ca607cad010b4733a`,
459,104 bytes, SHA-256
`504654291e47812ef7883f7f124879e921382fcd9ed4e0a4d08f88be3aefb6b5`) records
1,563 input-section contributions across the 26 libc++ members. It does not
prove that mapped bytes survive in the final executable.

A prior exact smoke artifact `vcs-read/410e26585a2e498795730bce37451744`
(SHA-256 `6d63d1b4fde218427a91dcca18595a68b770465d7c9ddf27a13af9f3616c519e`)
records Android 15/API 35 x86_64 emulator fingerprint
`Android/sdk_phone64_x86_64/emu64x:15/AE3A.240806.019/12368160:userdebug/test-keys`,
loader resolution of `libm.so`, `libdl.so` and `libc.so` under the Android runtime
APEX with provider hashes, real-loader rejection of missing/truncated GGUFs, and
one generated-only `Bonjour.` sample. This is a narrow emulator observation,
not language-quality, physical-device, ARM or other OS/ABI evidence.

The installed-package `clang_source_info.md` (SHA-256
`8ffa6ebc4941a0f0de492584444c08b65ce96ba32d824d674fd35aa0398f1454`) matches
byte-for-byte the 11,370-byte file at the exact public NDK r28c Linux prebuilt
path `platform/prebuilts/clang/host/linux-x86/+/refs/tags/ndk-r28c/clang-r530567e/clang_source_info.md`
(Gitiles fetch receipt `c6b5d31e58c2e6e7dfa17efd01dfaca7423eef0f74f97a48655f811cad612b90`,
decoded and hashed in `experiments/71eb0e35443a42bb9aad9653d89c2359`). This
confirms that the source-info metadata file matches that public tagged prebuilt,
not that the selected runtime archives or their NDK-repackaging postimages do.
The file records base LLVM revision `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`
and lists patch links at `llvm_android` revision
`e727bfb014bd436f581a66a450c939a6983a1fc3`, including the libc++ regex patch
`e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562`.
The separate patch-source manifest hashes four selected blobs; its entry for
that patch is 15,251 bytes and SHA-256
`4ff1cd2a122ecafc3d8920386bc3387b22c9b01e541931f9096b0f3d1047849d`. Fetching
the pinned Gitiles blob and decoding its base64 content reproduced that digest;
the patch changes `libcxx/include/regex` and two test files
(`vcs-read/b1b517450a194a5fa47c303332ccaf8c`,
`vcs-read/f3b8ee2ca7974deeac824a507c5cad88`,
`mizu_fetch/b107ecf1534603650358bfc8952e3e19aabf7ad6178923f1ebea780b1ff2757f`,
`experiments/b1866611880e4686a612f89302008f48`). The selected archive manifest
includes `regex.cpp.o` in `libc++_static.a` and `cxa_demangle.cpp.o` in
`libc++abi.a` (`vcs-read/ab2a722d9101498797b9aa41fefb731a`), which gives a
specific candidate patch/member relationship, not proof that the regex header
was read for that member, that the patch was applied to the packaged NDK build,
or that a resulting object has this postimage. The package source-info lists
many more patch links than the four blobs hashed by the separate capture, so
that capture is not exhaustive.

A later exact Android API 35 x86_64 NDK-terms capture at `mizu` SHA
`53bd7ce061d9e44e964efd2b58f01d613fa32dcb` retains manifest
`android-api35-x86_64-engine-probe/ndk-terms/manifest.json`
(`vcs-read/9f2665ce68844b35a58e3857a9157bad`, 2,754 bytes, SHA-256
`b7fc7e77ef754a2294afab82fb006bf71e485cef4e779ec2a7998a116eb95aa2`). It
lists ten records by path, size, digest and role, and explicitly excludes legal
classification and complete selected-member mapping. Its exact captured
`records/package.xml` (`vcs-read/fc2315cf846749b3b031956e907bb445`, 18,522 bytes,
SHA-256 `e755b0af09d7c9c5cbeaf17b0cdb6a0f8e10dcc381c7b7a6d8ab33871e410071`)
records NDK package revision `28.2.13676358` and an Android SDK license
reference, but no demangler path/member or hash. Its
`toolchains/llvm/prebuilt/linux-x86_64/NOTICE` record (130,424 bytes, SHA-256
`f96f763beb66a7ba7a667647fc64c0226ace875e590c831fdd9579ec1c1d91e1`) matches
the exact r28c `clang-r530567e/NOTICE`: decoded Gitiles receipt
`mizu_fetch/2fb4475f376f9f8df0b0b43143eae5ad816d108ea77bc7ac44b3eb28c80ad1af`
and bounded check `experiments/ff3804e4c9014b2a815c03f089c56a57` reproduce
that size and SHA-256 and Git blob `b051002f8a69f553700ee907ccd3c56d9a2c6c8e`.
A token-only scan (`experiments/86515ea4085e4d9593377e894fead9fa`) finds one
`libc++abi` mention in a context containing a license/copyright marker, but no
`libcxxabi`, `cxa_demangle.cpp` or `cxa_demangle.cpp.o` token. This proves
notice-file identity and one component mention, not a source/member mapping or
legal applicability. The installed-package root `NOTICE` (516,438 bytes,
SHA-256 `faf0dc52cf6ce9ab09a04b0c074a378dd2565ee1ed9bc1179d83793bcdba012e`)
and `sysroot/NOTICE` (494,921 bytes, SHA-256
`2905ac5c59628352af990c748a8f4c3675a04f36eca7914612e3068661d2c6a6`) are
candidate artifacts in the exact terms manifest (`vcs-read/92b2c1d4ef5149deaf23610ba7009161`).
A separate fetch of source-tree `NOTICE` at NDK tag `ndk-r28c` decodes to
577 bytes, SHA-256 `c870d52f42a8f93023b99a85fe68d02637d6b04e5f35bbcd7f98759adb4e4d49`,
and contains no `llama`, `ggml`, `regex.cpp` or `cxa_demangle` tokens
(`mizu_fetch/c68013097444e8a160775d3611a3161059c6a48170521a746637913f452eb451`,
`experiments/872c50a2a3e34a43aa3861a479a5e9fe`). It does not match the
installed-package root `NOTICE` record and cannot characterize that captured
file; the installed root and sysroot notices remain unscanned for these names.
This source-tree token scan establishes no member mapping or legal
applicability. A second bounded token scan of the same tagged host LLVM NOTICE
(`mizu_fetch/6fe9293b24009044dbedc1e8afc5c359ba4ad7146cca9eaab6cedf2456039581`,
`experiments/2434d094d3ac489a8df5d647a9f32b15`) finds two `libc++` occurrences
but zero `regex`, `regex.cpp`, `regex.cpp.o`, `libcxx/src/regex.cpp` or
`libc++_static.a` occurrences. It yields no explicit notice path to the selected
regex member described above.

The full `libc++_static.a` member-debug report at the same `mizu` SHA
(`vcs-read/acbfcf4f699f4162af907b137dc221ab`; whole-file digest
`efd69667f3de2dca5447bea194b8b9f0bf918b8637ac98528b77711e705014dc`) binds
archive SHA-256 `893dc67b8c7eef4000af6e582421a14ea7e5fdec97249496005fc3a48f7d7099`
and the exact link-map SHA-256 `2402cfa450db1486d103f60f64f245923afd639b74f2a1b2b06944f340936fbd`. Its aggregate counts are 26 compile units, 26 line tables and 1,506 line-table file records, with zero file MD5 values; it supplies no source-byte hash for the selected `regex.cpp.o` member documented above.

At that same publication, `ndk-member-debug/libcxxabi.json`
(`vcs-read/4f2684d6c8c54c939e1f5625620543d1`) binds archive SHA-256
`11ff6729a881f3d1a2e72c2a9c4bd2c096e02c5dfb3858d942405e0514b7b95c`, the
`cxa_demangle.cpp.o` member SHA-256
`8807afd3edd4b1dd569cefe42bfc7596060fdd7313a46003632db2d62a492930`, and the
DWARF candidate path `libcxxabi/src/cxa_demangle.cpp`; its 313 line-table file
records have zero MD5 values. The terms manifest supplies no hash join from
these notice files to that archive, member or candidate source. The separate
patch-source manifest (`vcs-read/6506d9b49c6a408cafafae4d45772797`) hashes the
`move-cxa-demangle-into-libcxxdemangle.patch` blob, but records no build outcome
or notice-to-member relationship. DWARF paths and source candidates still do
not prove installed member source bytes; patch-to-input and patch-to-surviving-
section provenance remain unresolved. Applicable terms, notice set and
user-accessible delivery, selected-section/runtime closure, and redistribution
authorization remain open; Android engine adoption stays disabled.

The exact NDK r28c packager source supplies a package-level, not member-level,
notice join. `ndk/builds.py` defines `BASE` and `TOOLCHAIN` notice groups and
defaults modules to `BASE`; at the same tag, `ndk/checkbuild.py` assigns the
`Clang` module to `TOOLCHAIN` and yields the prebuilt LLVM toolchain `NOTICE`.
`create_notice_file` collects and deduplicates complete notice texts by group,
and the build path writes the aggregate as `$NDK/NOTICE.toolchain`
(`mizu_fetch/71559f3260d13c87a8fd1c70a443664d0ec6453414aafce9eaff339a2d5a3f3c`,
decoded 22,183-byte `ndk/builds.py`, SHA-256
`97832f775c6c41bc0d52259a21c140898b706c15b93ec5f5fbba2d9506bd860b`;
`mizu_fetch/295f97bb3d0f7a80525b8ebbca1c67ab5f0426d81249c2c357f96d5fb83faf92`,
decoded 93,695-byte `ndk/checkbuild.py`, SHA-256
`3424012b2d155131e14788dc3fe82e011a4597064a91f83c0390b0489c33d114`; bounded
scans `experiments/31f0632b672c444ab28cb122e8aacc9a`,
`experiments/0116eb2d345d4336a07384e0a59fd954`,
`experiments/52b63d22254f4d418adf2e527156ad49`). The captured NDK terms
manifest lists the root `NOTICE.toolchain` as 799,639 bytes, SHA-256
`789714a9076571c580cf531bdcebec776a4d889c12c3c1108adafc6e4338710a`
(`vcs-read/502f279cc6ac4efd9a6cf9c78850c802`). The scanned declarations
contain no `regex.cpp`, `regex.cpp.o`, `cxa_demangle.cpp` or
`cxa_demangle.cpp.o` path tokens. This is the r28c source-level aggregation
mechanism, not an attestation that the captured package was produced by this
invocation, a notice-to-member applicability map, or source/postimage identity.
The selected-member notice, legal applicability and redistribution gates remain
open.

### Windows runtime and delivery gate

The latest retained Windows engine-probe provider capture is publication
`7af8a0d2b7137ed1744cf91ecc2590c8311e30bd8610b3eae392e426956ff9ca` / SHA
`c93832fb23347f50350eb3afd6caa0f796ffa7e0` (job `132531217461`; status
`vcs-read/deae3dd2ab9a489a83f94e9dbab8bff4`, log
`vcs-read/c3861e006741403c8bc6e06fad4951c9`). Its `runtime-providers.json`
artifact (`vcs-read/50ce6d4f109d4574bd61f618dd31ea57`) is 5,692 bytes with
SHA-256 `a7ddcf27a10e56514bab1bffb58a4f90945ed435094a021ccc06c571d4b1bf48`.
It binds a pre-entrypoint `llama-simple.exe --help` capture to executable
SHA-256 `9254f8bf41f2e8aae5c3f6d185a67d2499a102c03b85fdf7fd209e817d1674b5`
and linkage SHA-256
`7d8df4f8bbfaa36fc68dca010e4d4716b18adb93ee11781f91e5d54483c5a4a1`.
The report records 14 direct imports, zero delay imports, nine API-set
contracts, 11 loader-resolved providers and zero redacted paths. Direct imports
include `MSVCP140.dll`, `VCRUNTIME140.dll` and `VCRUNTIME140_1.dll`; each
resolved under `windows/system32` at version `14.51.36247.0`:

| Provider | SHA-256 | Observed version |
| --- | --- | --- |
| `MSVCP140.dll` | `7c26614e1d733892c2deac7e245ce115504b1d80592dd0a01b08e3e5a55f89ca` | `14.51.36247.0` |
| `VCRUNTIME140.dll` | `d1f4225df2cd877dbf130d5668a021dce3f94118455ff5ec952061c30afc9ce7` | `14.51.36247.0` |
| `VCRUNTIME140_1.dll` | `a7146c08f89fe5b04541ab507cdb59ff7b44534d4ba3c668a426c6450a03434e` | `14.51.36247.0` |

The observed providers have cache-only `WinVerifyTrust` signer status `Valid`;
no online revocation retrieval or provider binaries are retained. This is one
CI-runner loader observation, not Windows runtime entitlement or redistribution
authorization. The capture records path, version and cache-only signature
status, not installation history: `windows/system32` does not establish whether
the VC++ DLLs came with the OS image or were installed by a Redistributable, nor
the applicable installation license. It does not establish runtime-absent or
Windows 11 behavior.
On exact publication `dd4e37f6eb785d982748827cc7f6088b50374814fb3d0a1c3e7c96a30b9b70f5` / SHA `4ae1b83eace3ec3cd3c97bb92d0b427ac9b63ee6`, regular CI run `43572760207` built the Windows Release app and uploaded its sanitized import summary (`vcs-read/92415740d19d42068722ef239fe3621a`). The x64 `kotoha.exe` is 91,136 bytes with SHA-256 `5326df2ebc099d7ee5d98159bb97ef2b2ccfe8d9eda9e9280c1ae7b407a05e66`; it directly imports `msvcp140.dll`, `vcruntime140.dll`, and `vcruntime140_1.dll`, with no delay imports. The same job (Windows Server 2025) failed at the pre-entrypoint provider capture with `Ambiguous provider basename` (`vcs-read/ba84ac57b53a469b833e44badee38fdb`), so it produced no Release provider artifact; the duplicate name and paths were not retained. This does not establish which provider files were loaded, their versions or signers, installation provenance, Windows 11 behavior, or redistribution rights.

The helper now treats repeated observations of the same normalized case-insensitive Windows path as one provider, but still rejects distinct paths sharing a basename. Its ambiguity error reports only the already-sanitized basename, not an absolute path. Exact CI has not yet exercised this correction.

The developer-only Windows engine-probe workflow captures
`LOAD_DLL_DEBUG_EVENT` file handles for `llama-simple.exe --help` before its
entrypoint. The regular Windows CI job now also applies the same bounded helper
to the built Release `kotoha.exe` with no arguments. It captures the actual
pre-entrypoint loaded provider set, hashes observed files, records file/product
versions and cache-only Windows trust status without online certificate
retrieval, and classifies paths under the app directory or `%SystemRoot%`;
providers outside those roots are represented by basename only. Direct ordinary
PE imports must tie to observed module basenames; `api-ms-win-*` and
`ext-ms-win-*` remain contract names, not fabricated DLL paths. For the app
capture, `dumpbin /HEADERS /DEPENDENTS` text is written only to a temporary
runner file and removed in `finally`; the artifact contains only the sanitized
manifest and summary, not the linkage text or absolute paths. The debugger
terminates the process at the initial breakpoint before the `kotoha.exe`
entrypoint; this observes loader-resolved dependencies, not post-entrypoint
loads, and is not a Windows 11 or runtime-absent test. The Windows CI job does
not install, copy or bundle a VC++ runtime. Existing engine-probe defaults are
a 60-second debug wait and 256 provider/import records;
`ENGINE_RUNTIME_DEBUG_SECONDS`, `ENGINE_RUNTIME_MAX_PROVIDERS` and
`ENGINE_RUNTIME_MAX_IMPORTS` configure them. The engine-probe workflow's
15-minute job cap bounds its capture; the Windows CI job separately bounds its
Release capture through the same 60-second helper timeout and 30-minute job
cap. These are capture limits, not the Windows loader or every supported
runtime. Each result is one host observation only, not redistribution
approval.

Microsoft's [Visual Studio 2026 REDIST
list](https://learn.microsoft.com/en-us/visualstudio/releases/2026/redistribution)
says a validly licensed copy may distribute listed files unmodified, subject to
the edition's license terms. It lists the Visual C++ runtime files under
`VC\redist` except the `debug_nonredist` folders and names the runtime merge
modules. Microsoft Learn separately states that distributing the VC++ runtime
package, merge modules or individual binaries is limited to licensed Visual
Studio users and governed by those terms. The current v14 deployment guidance
requires a matching architecture and a Redistributable at least as recent as
the build tools; it recommends the current supported package. Deployment and
support decisions remain distinct from the conditional redistribution rules
above. The operator explicitly confirmed that Kotoha has no Visual Studio
license entitlement or agreement and no basis to redistribute Microsoft VC++
runtime DLLs (`operator/kotoha/a-e1ceeae8-r1-1794137634`). Do not ship the
observed MSVC runtime DLLs, a redist installer, or treat the CI runner's
`windows/system32` copies as product files or proof that users have the
runtime installed.

**Conditional deployment decision:** if Windows x64 engine adoption is later
approved, prefer a user-managed prerequisite over redistributing the runtime.
Tell users to install the current supported Microsoft VC++ v14 Redistributable
(x64), at least as recent as the pinned build tools, from the official [latest
supported VC++ redistributable page](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist?view=msvc-170), then restart Kotoha.
Link to Microsoft's page only; do not bundle DLLs or the installer and do not
download or install it silently. Planned missing-runtime guidance must name
the x64 prerequisite, link to that page, explain the restart, and stop before
launching the dependent process. If the Kotoha runner itself cannot load
without the runtime, the check must occur in the installer or a separate
launcher: an app UI cannot display guidance before its own loader failure.
The latest app Release capture is from run `43703481622`, publication
`8bcf0a2f5ea4c878474efca1c3dac4550d32637ac6b7ecfd5982b2786f770221` / SHA
`a261cce924d3214d220ae61ba3c23989c2dccd58`. Its exact artifact
`windows-release-import-summary/windows-release-import-summary.json`
(`vcs-read/2a9940db622942038764072dd6f80785`) binds x64 `kotoha.exe`
(91,136 bytes; SHA-256
`5f51b52f8dd3c086e154606345108918f731b25daacfa753b7723b2e25a88967`) to 17
direct imports, including `msvcp140.dll`, `vcruntime140.dll`, and
`vcruntime140_1.dll`, with no delay imports. The paired pre-entrypoint runtime
capture `windows-release-runtime-providers/runtime-summary.txt`
(`vcs-read/80c6e4e401c24f87a7cb417b238a781e`) records 42 providers, six
API-set contracts, and no redacted paths; it resolves all three VC++ providers
from `windows/system32`, version `14.51.36247.0`. Its signature observations
use cache-only `WinVerifyTrust`, not installation provenance or legal
entitlement. The exact CI log
(`vcs-read/856fb410cfa74825998e53a7b43258c1`) identifies Windows Server 2025
Datacenter, build `10.0.26100`, and confirms the bounded initial-breakpoint
capture. These are observations of one app-release runner with the runtime
present, not installation provenance, Windows 11 or runtime-absent behavior,
or redistribution authority. No runtime files were copied or approved, and this
app capture does not establish the separate llama.cpp candidate's dependency or
provenance. The operator confirms no paid CI runner or additional host will be
provided; standard hosted CI is the only available target
(`operator/kotoha/a-de1f783a-r1-1794644102331`). Keep the Windows 11 and
runtime-absent gates unverified. This is not a selected deployment path or
redistribution authorization.

**General-desktop floor decision (not yet validated):** Windows 11 x64 on a
currently supported Windows 11 release. Microsoft lists Windows 10 Home/Pro
support as ended on 2025-10-14, while Windows 11 Home/Pro remains
in support as of 2026-11-14. The existing `windows/runner/runner.exe.manifest`
compatibility entry is commented “Windows 10 and Windows 11”; it is not a
tested product support contract. The current v14 runtime's OS compatibility
also does not establish Kotoha's. CI currently uses `windows-latest`, and the
provider capture observes one runner with the runtime already present; neither
validates a Windows 11 client or the missing-runtime path. Do not advertise this
support floor or enable the engine until a clean Windows 11 x64 test validates
both runtime-present and runtime-absent behavior and confirms the release
runner's dependencies. Windows 10 LTSC or other exceptional servicing
arrangements require a separate support decision. This is necessary but does not
close the independent source, terms, notice, or redistribution gates.

Windows engine adoption remains disabled. The exact provider binaries and
runner license terms are not retained.

Microsoft Learn pages rechecked 2026-11-14: VS 2026 REDIST receipt
`mizu_fetch/7803f903ad50092c27dea8a7dd86047c0daeae28efd85e7a73e02f4af210cb18`,
SHA-256 `47760a35d83bb02d2931fdb7b2259dc2afe246c705f9fe58d5a7377287f267ba`;
VC++ redistribution page `mizu_fetch/b0d0345b2efd2615ecc5e6097ae80cf262d00d455d4edcbbd487b69f05efa143`,
SHA-256 `68a3961bffcf4ee9db3a20989e33fca343cb3ea4e884693e8b6d2f04880d5f5f`;
latest supported runtime page `mizu_fetch/bd28bbbc022f4b56819fde3571ce96f02f20c895742e824fd02b297a9f74d0bd`,
SHA-256 `8c0f9dbf2b057c38575b95460d05cdbefac1d2f97b5b68449b2ecf9e7647e891`.
Windows lifecycle pages retrieved 2026-11-14: [Windows 10 Home and Pro](https://learn.microsoft.com/en-us/lifecycle/products/windows-10-home-and-pro),
`mizu_fetch/c9deb300d3a63ebeb62194b0709896fd2cc8f39b426d2225ea9f7738ede76125`,
SHA-256 `acc836899cdb87d21b5d728d67d52a6a9d6691d62b2bda0be24d615b134e0451`;
[Windows 11 Home and Pro](https://learn.microsoft.com/en-us/lifecycle/products/windows-11-home-and-pro),
`mizu_fetch/dbdfd852a911d624eb1c8a0d167fdf4b31a565366e5134b45b40098f261b0542`,
SHA-256 `5d5ea7e5074b1b3ce68b2e554bbd3f3cd4e57f56cef1f0f369a311a14f7ef628`.

Microsoft documents the Universal CRT as a Windows OS component included in
Windows 10 or later and Windows Server 2016 or later; older supported systems may
receive it through Windows Update, while local deployment is subject to specific
restrictions. The system UCRT is always used on Windows 10/11 even if the app
contains a local copy. This is conditional OS guidance, not a product support
floor. Windows 11 x64 is only a proposal above; the floor is unvalidated and
this `windows-latest`
runner's exact OS build is not captured. Thus API-set contracts do not establish
the UCRT provider across all supported product targets; this CI run observes the
provider on one runner only. Microsoft Learn page retrieved 2026-11-08: `mizu_fetch/30c74266cc7b61875a639168acac25a15014b7d83333442769b820c29e735f2b`,
SHA-256 `ffb73fffc0daf9f3f973b39a7691c59d50fe79184d82e23e3ae00dc69feb568e`.

KERNEL32/ADVAPI32 and UCRT providers are now observed on one CI runner, but
supported-Windows provider and terms review remains. VC C++/vcruntime DLLs are
**not assumed OS-provided**; the exact run observed them in `windows/system32`.
For any product runtime, match its exact provider identities to the selected
installation's REDIST list and terms. Record provider, linkage, redistribution
and approval under policy. Do not ship runner DLLs or infer redistribution
permission from dumpbin.

Before adoption: close generated/header and selected-term gaps above, then ship
complete selected notices alongside the engine and expose them through the app's
existing license action (including all intrinsic attributions and applicable
data/runtime notices). CI logs or this audit are not user-accessible notice
delivery. No engine notices/assets are added to the app before selection is
approved. Product brokering/session-only consent, model/language reporting,
cancellation/resource failures, verified no-network/no-text-persistence behavior
and Flutter integration remain separate gates. The watchdog is not cancellation
evidence. Draft persistence retains its existing security/recovery gates.
