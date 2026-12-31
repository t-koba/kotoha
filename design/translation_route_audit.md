# Translation-route audit

## Current product state

Kotoha keeps the manual Android text workspace at `flutter.minSdkVersion` and
retains the manual-workspace ABIs. The local translation runtime is built and
packaged only for API 35 `arm64-v8a` and `x86_64`; a native capability probe
exposes the translation policy and accepts native jobs only for API 35+ 64-bit
processes on those ABIs. Other Android devices keep manual editing, import and
export but have no local translation action. On supported devices, the app root
configures only the exact user-local PLaMo 3 Translate 0.8B Q4_K_M package for
English → Japanese and Japanese → English. The user supplies the model; Kotoha
does not bundle or download it, and inference uses no remote translation
service. A user must review the package terms and separately grant runtime
consent for each session. Generated text stays in memory, starts pending review,
and is written to the encrypted draft store only after an explicit save. Other
platforms, models and directions remain unavailable; this profile makes no
general quality or consumer-device performance claim. Each job has a
configurable generation budget (defaults 2048/128/8); see the Android local
generation budget in the README.
Generated output is applied only to the workspace's in-memory translation field.
It is not written to the encrypted draft store until the user explicitly
chooses Save or Save and exit. The synthetic-output widget test and the
real-model Android app-route test inject a recording draft store and assert
that translation and editing do not call save. This protects the app store
boundary; it does not establish native-runtime logging or writes through other
paths.

## Selected personal-use model: PLaMo 3 Translate 0.8B

The operator selected PLaMo 3 Translate 0.8B Q4_K_M as Kotoha's personal-use product model. Users supply the package locally; Kotoha does not bundle or redistribute the model, and no alternate model is approved or needed. The developer fixture manifest pins `pfnet/plamo-3-translate-0.8b-GGUF@437115d67f543bcf630eac1cdc0735f8cdee4b2e`, the Q4_K_M GGUF (SHA-256 `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`), and English/Japanese Community License files (SHA-256 `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` and `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a`). These are separately acquired inputs, not repository assets or bundled weights. The developer smoke requires explicit per-invocation acceptance of the pinned English license bytes and verifies the other pinned fixture; this does not create publisher authentication or product consent.

The operator confirms that this is personal, noncommercial use of their project under Article 3(1),
that Article 3(3)’s commercial-use conditions do not apply, and explicitly authorizes this pinned
evaluation on an ephemeral GitHub-hosted runner. The operator does not claim separate PFN
permission. The model weights and generated translations are not bundled or redistributed; reassess
the use basis if Kotoha is sold or used in a business. This records the operator’s stated scope, not
publisher authentication or a distribution grant. The import binds the selected PLaMo and
English/Japanese license bytes to explicit terms acceptance, preserves `user_local` provenance
without a signature or publisher authentication, and uses the shared package review/storage flow.
The current F01 report, exact-run provenance and progress diagnostics are maintained in the
[translation-quality screen](translation_quality_screen.md). They are finite developer diagnostics,
not confirmed semantic errors or a general quality claim. The current product route is limited to the two assessed directions and keeps review warnings visible; the vector is not a direction-level quality threshold. Independent evidence of material meaning loss would remove the affected direction with its reason stated. English → Kannada remains outside the pinned model’s documented coverage.

## Evidence and remaining gates

Ordinary published pushes keep `run_plamo_inference=false` and exercise only
synthetic lifecycle coverage. The separately dispatched, input-free `Android
PLaMo inference evidence` wrapper has no model-path input; it sets the pinned
English-license digest, `run_plamo_inference=true`, and import-only disabled.
Its reusable job fetches and verifies the pinned license and Q4_K_M package into
`$RUNNER_TEMP` on the isolated GitHub runner, stages that verified copy into a
disposable API 35 emulator, and exercises the local app import and translation
routes. The package is not a repository asset or part of an ordinary app build,
and the supported product route still expects a user-supplied local package
rather than an app network download. The emulator is disconnected before
inference. This is authorized evaluation evidence, not a distribution grant. Its native F01 run measures only the two directions declared by the
evidence route policy; schema 4 records other vector directions as
`not_assessed` with `route_not_configured`, distinct from
`inference_not_attempted` after a runtime failure, rather than requiring them
as an all-direction gate. The separate Flutter app-route tests remain the
end-to-end checks for those configured directions.

Run `52822565343` also removed the selected source before the native consumer
and workspace route tests reopened the app-private copy. The Flutter route tests
used the same two-direction prompt policy now supplied by the supported
Android app root, re-reviewed the stored package, required session terms
acceptance and a separate runtime grant, checked target-language output, edited
it, and removed the temporary package. The workflow required no active default
network before and after workspace translation; that is not continuous traffic
monitoring or proof that no connection was attempted. The results cover one
API-35 emulator and one AOSP provider, not arbitrary providers, human quality,
consumer-device performance or release installability.

The card asks before starting a translation that would replace existing text.
Declining leaves the draft alone. Changing the source, target or applicable
glossary instructions during inference cancels the job; only a complete, current
result replaces the target. Each generated result starts pending review,
even when identical to reviewed text. Editing does not mark it reviewed.
The reminder travels with the draft and triggers the usual output warning;
card labels do not assert authorship.

Only one card can translate at a time. A submitted batch may finish while
hidden, but no other card is queued behind it and retries require a visible
workspace. If another batch is needed in the background, Kotoha explains
that translation stopped and leaves the card unchanged. Stop suppresses
late results even if the cancellation request fails; only the original
translation reply can confirm release. Stop is cooperative: weight verification, model loading and
CPU graph execution check the same cancellation flag. The CPU backend can
stop between graph nodes during prompt evaluation, not just between output
tokens. The worker discards the interrupted context before reporting the
terminal event; this does not guarantee a fixed cancellation latency.

The workspace distinguishes request size (including glossary and exact prompt
token limits) from reported resource exhaustion. A load or context failure alone
does not establish memory pressure. Neither failure replaces the card.

The native batch continues past truncated or malformed UTF-8 output without
committing that segment. The workspace and host benchmark retry only missing
segments by splitting their inputs at grapheme boundaries. A segment that
cannot be split remains a failure; neither path substitutes replacement
characters or treats partial text as a complete translation.

The inference workflow disconnects the disposable API 35 emulator after
fixture staging (airplane mode and Wi-Fi off). It requires Android to report
both airplane mode and no active default network before the native test and
before and after workspace translation. These checks test whether translation
needs connectivity; they are not continuous traffic monitoring or proof that
no connection was attempted. The runner still downloads build inputs and
fixtures. The debug app retains `INTERNET` for Flutter tooling and uses
loopback. The shared CMake configuration disables the llama.cpp server,
common utilities and GGML RPC backend. Separately, unsigned Android release
CI checks the packaged manifest with `apkanalyzer` and rejects `INTERNET`,
including requests merged from libraries. This checks the app's own
permission, not the behavior of external document providers. The Android app
keeps Flutter's minSdk and manual-workspace ABIs; CMake builds the inference
runtime only for API 35 `arm64-v8a` and `x86_64`, and the native API/ABI probe
registers it only on matching 64-bit processes. Exact release-artifact
membership, transitive platform resolution and distribution closure remain
separate checks.

On eligible Android devices, the constrained route is enabled. The following
evidence and release gates remain open:

- **Deployment:** `userLocalPlamoPrompts` declares `en` → `ja` and `ja` → `en`,
  keyed by exact direction, user-local provenance and the importer’s pinned
  manifest digest. The Android app root supplies this policy only after the
  native capability probe confirms API 35+ and a 64-bit `arm64-v8a` or
  `x86_64` process. The default app retains Flutter's minSdk and manual ABIs;
  CMake skips the translation runtime on other ABIs. No other model or
  direction is configured. Separate
  emulator app-route cases exercise both directions; a failed case does not suppress the next after confirmed
  cleanup. In run [52450956147](https://github.com/t-koba/kotoha/actions/runs/52450956147)
  on SHA `ae1c8f76a0d83b600effd112df70c8fd8b0cc5ce`, selected-folder import,
  offline checks and both app-route cases passed; the two route
  measurements appear under Device performance. The separate native
  `EvidenceRuntimeTest#testRealPlamoTranslatesOnEmulator` failed. Its schema-3
  F01 status records `poll_deadline` after 4/8 segments, with cleanup
  confirmed, for English → Gujarati and English → Malayalam; both remain
  unassessed. This is not a language-quality finding, and app-route success is
  only technical smoke. A signed namesake cannot inherit the policy; a policy
  entry alone neither loads a model nor authorizes its use. The finite F01
  screen does not establish human quality or broaden the two supported
  directions.
- **User-facing package and consent:** the API 35 evidence run `52822565343`
  on SHA `f74e5c0b25235e9c4749140b8a09de02ea828878` passed
  `evidence-runtime-plamo-selected-folder-import-flow` once
  (`vcs-read/5363fae20a304d4d94ad3bb531ad57b3`).
  `PlamoImportFlowTest.testSelectedFolderImportCopyAndFreshSelection` exercised
  the read-only, non-persistable AOSP DocumentsUI tree picker; an integrity
  confirmation dialog before folder selection; terms, provenance and per-file digest review;
  session acceptance; separate copy consent and fresh selection; app-private
  copy; and a fresh selection for source-file verification. After source
  removal, the Flutter app-route tests reopened the stored package, required
  new terms acceptance and a separate session-only runtime grant, then
  exercised the two configured directions. At that historical source revision the app root had no deployment prompt
  policy; the import test still confirmed that package import alone did not
  grant runtime permission. The current root policy is covered separately by
  the Android platform-policy contract test, which requires native route support
  before exposing it. These results cover one API 35
  emulator configuration and provider, not an exact release install or other
  providers; package, integrity, provenance and runtime-authorization checks
  remain fail-closed.
- **Native notices and route rights:** the selected source archive is pinned to
  `ggml-org/llama.cpp@22d68b8ac3be9f81121b52268de6a8d094dacc07` with SHA-256
  `b076a0dadd967e4aae2c33cfe3cbd4d73d1937182b52198ceceb7280d0dd2dc5`. Its
  exact upstream top-level `LICENSE` is MIT (fetch receipt
  `9be39e6debd78777cad228b853a0ca47b371ce9257c7937d2132c9b0d7de51f1`).
  Kotoha’s CMake path pins that archive and disables non-CPU acceleration,
  OpenMP, BLAS, and other optional backends; the API-35 runtime build links
  llama.cpp plus Android system libraries only for `arm64-v8a` and `x86_64`.
  Other Android ABIs retain the manual workspace without this runtime. The
  Flutter app declares
  `assets/licenses/llama.cpp-MIT.txt` and registers the common MIT grant
  with the ggml copyright and adaptation notices.
  The schema-8 [link inventory generator](distribution_evidence.md) records
  ordered direct `DT_NEEDED` names and the ELF build ID when present for every
  packaged `lib/<abi>/*.so` member. The exact schema-8 APK inventory from CI
  run `52688885818`, attempt `1`, on published SHA
  `d406efceea713615a2773f3f4cfd91e9d3014883` binds `app-debug.apk`
  (175,582,681 bytes, SHA-256
  `a6e95e97bd7064db5ef15b2aeeb6559c4ea21c33db606b8dcc2398902703b88c`);
  its 12,382,510-byte report records schema 8, the source SHA and run ID
  (`vcs-read/b5da4831029c41f7abcc8ea766f5aa73`,
  `vcs-read/6c262d2f432b4bd5a3bac0971c347105`). This closes the prior
  per-DSO direct-import inventory gap, but does not establish transitive
  dependency closure or on-device resolution. The generator also records
  NDK-relative archive paths and digests, selected member hashes and Git blob
  SHA-1 identities, alongside Kotoha/llama project compile-input provenance.
  The historical exact artifact from CI run `52627991676`, attempt
  `1`, on published SHA
  `d716e73f489f36394508f163300214c18a74bc97` matches all four extracted NDK
  runtime archives on both packaged ABIs to the exact r28c Gitiles tree
  entries, including `libc++_static.a`; see its SHA-256/blob table in
  [distribution evidence](distribution_evidence.md). This establishes
  whole-archive source identity and digest for each selected NDK runtime
  dependency; it does not attribute every extracted object to a source file
  or patch. Under [`dependency_policy.json`](specs/dependency_policy.json),
  source and digest plus complete applicable terms and notices are recorded
  per dependency. Object-to-source/patch attribution is useful additional
  provenance, not an independent policy gate once the dependency and its
  terms are established. The remaining release questions are complete runtime
  dependency and notice closure, platform-library resolution, distribution
  scope and acceptance. Neither this evidence nor personal-use model
  authorization clears the whole runtime for distribution; notices still
  apply regardless of pruning.
- **Adaptations under MIT:** `ggml/src/ggml-cpu/ops.cpp:6316` credits
  [YaRN](https://github.com/jquesnelle/yarn/blob/995db5b575e75230b3384d658f8b944c9662f775/LICENSE);
  `src/llama-vocab.cpp:249` credits [ggllm.cpp](https://github.com/cmp-nct/ggllm.cpp/blob/0dc65eb735f90f82143ead9dedb66e73fa25d114/LICENSE).
  Preserve both ggllm copyright lines. For the Arm-derived vector exponential
  in `ggml/src/ggml-cpu/vec.h`, use the [MIT option](https://github.com/ARM-software/optimized-routines/blob/10d373fddfb993c618f5b62efd3e0cfd620f9f76/LICENSE)
  and retain both the project and `math/v_expf.c` copyright lines. The
  `float32x4_t x` and `__m128 x` definitions of `ggml_v_expf` match the
  additions in [Justine Tunney's contribution](https://github.com/ggml-org/llama.cpp/commit/934266c0e0b2aa9781fdba2deb112c161ff038a9)
  byte for byte (declaration through closing brace and LF, 1,399 and 1,698
  bytes). Rely on the [direct upstream submission](https://github.com/ggml-org/llama.cpp/pull/7154)
  to the [MIT repository](https://github.com/ggml-org/llama.cpp/blob/8c570c9496212073079476651c7517c02581101f/LICENSE)
  under [GitHub terms D.6 at submission](https://github.com/github/site-policy/blob/759baeb791cc1640639b2fdf974a29bf9b93bc48/Policies/github-terms/github-terms-of-service.md#6-contributions-under-repository-license),
  not a separate Gist. No superseding agreement was identified. This basis
  concerns the contribution; it does not establish the exact historical
  Arm revision or license unrelated llamafile code.
- **Unicode data:** both runtime links include `unicode-data.cpp.o`.
  The pinned `src/unicode-data.cpp` and `scripts/gen-unicode-data.py` match
  the [audited files](archive/engine_probe.md) by SHA-256. Only the canonical
  normalization tables identify Unicode 16.0.0; the generator also uses
  Python’s `unicodedata` and an unversioned UCD `latest` URL. Do not infer
  a single historical version for the entire file. Supply Unicode License V3
  for all the derived tables together with the [bidi data](unicode_bidi_audit.md)
  under **Unicode data (bidi and llama.cpp)**. The complete shared notice
  matches the [CPython UCD notice](https://github.com/python/cpython/blob/751707414cc7d2a7a7f0fa7552fa02c963d6a902/Doc/license.rst)
  after removing document indentation. This identifies the current terms,
  not the original producer’s inputs or exact historical notice.
- **JSON and Abseil notices:** `kotoha_runtime.cpp` directly includes the
  pinned archive's `vendor/nlohmann/json.hpp` (SHA-256
  `08f19bbcc66ff3082f5caf58867b1232987dba98d82e2b29d870722fce42776b`).
  It identifies as 3.12.0 but is not byte-identical to that upstream tag.
  `assets/licenses/nlohmann-json-native.txt` carries the
  [MIT terms](https://github.com/nlohmann/json/blob/v3.12.0/LICENSE.MIT)
  and the header's Hedley, UTF-8 and Grisu2 credits. The header explicitly
  identifies an [Abseil excerpt](https://github.com/abseil/abseil-cpp/blob/10cb35e459f5ecca5b2ff107635da0bfa41011b4/absl/utility/utility.h)
  under Apache 2.0. Retain both copyright years and supply the full Apache
  text shared with JNI. The app registers both assets; the evidence APK
  inventory requires both. This covers those sources, not all linked code.
- **Android C++ runtime notices:** the evidence target requires `c++_static`.
  For libc++, libc++abi, libunwind and compiler-rt, `LLVM-runtimes.txt` supplies
  the LLVM exceptions to the shared Apache 2.0 text and the MIT option of
  the legacy dual license. The four `LICENSE.TXT` files in
  [LLVM 19.1.0](https://github.com/llvm/llvm-project/tree/llvmorg-19.1.0)
  match the [archived component digests](archive/engine_probe.md) for NDK
  28.2.13676358's upstream base `3b5e7c83a6e226d5bd7ed2e9b67449b64812074c`.
  The app registers these notices irrespective of which members are
  extracted. The policy still requires full upstream terms and notices for
  every dependency in the packaged runtime; package-level `NOTICE` text alone
  does not establish that closure. See the
  [compiler-rt review](#android-compiler-rt) below.
- **CityHash:** the [x86_64 probe](https://github.com/t-koba/kotoha/actions/runs/51909820448)
  lists `sysroot/usr/include/c++/v1/__functional/hash.h` in `android-selected-sha256.txt`.
  SHA-256 `5c007b6c8178fd4c8d116b70fab33d066b4b6baf43eea153faebe2e7f4f6af66`
  matches the [r28c prebuilt](https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+/refs/tags/ndk-r28c/clang-r530567e/include/c++/v1/__functional/hash.h)
  and [LLVM base](https://github.com/llvm/llvm-project/blob/3b5e7c83a6e226d5bd7ed2e9b67449b64812074c/libcxx/include/__functional/hash.h#L44-L46).
  This header identifies CityHash64 for 64-bit `size_t`. Include
  [Google’s notice](https://github.com/google/cityhash/blob/f5dc54147fcce12cefd16548c8e760d68ac04226/COPYING)
  with the identical MIT terms in `LLVM-runtimes.txt`. This is a precaution
  for inline code, not a claim about the exact CityHash revision or surviving
  APK instructions. Extraction of `hash.cpp.o` alone would not establish either.
- **Quality:** the [matched no-context WMT24++ screen](translation_quality_screen.md) completed
  all 400 examples in run `52001648866`; English to Japanese, Gujarati, Kannada and
  Malayalam each fell below the predeclared −3 comparative screen. The document-context
  experiment completed 100 examples for each supported English-source direction, with all
  three lower bounds below −3; the independent WMT23 Japanese → English screen completed
  100/100 with a lower bound of −4.25. These are comparative/automatic results, not F01
  route thresholds. The latest exact input-free F01 vector-v3 report is run `52822565343`
  on SHA `f74e5c0b25235e9c4749140b8a09de02ea828878`. Its schema-4 report records en-ja 7/8
  preserved with a proper-name mismatch and ja-en 6/8 with comparison and prohibition
  mismatches, with zero reversals; en-gu and en-ml are `not_assessed` with
  `route_not_configured`. The native F01 consumer case and selected-folder import both passed.
  Run 52785076275’s poll deadlines for Gujarati and Malayalam are historical progress
  diagnostics, not quality outcomes. Finite-vector mismatches are limited automated findings,
  not confirmed errors or an all-cases admission threshold. Completed directions remain subject
  to separate exact-direction route gates; independent evidence of meaning loss keeps a
  direction unavailable. English → Kannada remains outside documented model coverage. The
  [F01 screen](translation_quality_screen.md) gives current outcomes and artifact details.
  Comparative measurements do not establish human quality or device performance.

- **Device performance:** the opt-in app-route tests exercise English →
  Japanese and Japanese → English using the default budget. The metrics file
  records tap-to-first-nonblank latency by direction; the greater value is the
  worst-direction smoke measurement. It also records process-lifetime peak RSS
  before and after each route; these cumulative high-water marks do not isolate
  model memory per direction. Run 52822565343 on SHA
  `f74e5c0b25235e9c4749140b8a09de02ea828878` recorded both route rows in its 159-byte
  `android-plamo-workspace-1/plamo-workspace-metrics.csv` (SHA-256
  `969acc8e9643dc22c12021ff60a06c4cbc938f9dacf6f7dc84d70b0d89760c`): en→ja at 23,673 ms
  and ja→en at 21,986 ms tap-to-first-nonblank. Process-lifetime peak RSS rose from
  563,867,648 to 1,255,792,640 bytes for en→ja and from 1,255,792,640 to 1,274,589,184
  bytes for ja→en. These cumulative high-water marks do not isolate model memory; this
  single hosted API 35 emulator run is not a device-speed or memory claim. Its native
  F01 consumer case passed for the two configured routes; the other vector directions were
  not attempted under the route policy.
  The retained measurements below are earlier English → Japanese-only emulator runs for
  historical comparison. Before the Android evidence build
  explicitly selected `-O2`
  for `ggml-cpu`, two runs at the default 2048/128/8 budget took
  [77,817 ms](https://github.com/t-koba/kotoha/actions/runs/51901387176) and
  [77,856 ms](https://github.com/t-koba/kotoha/actions/runs/51903588289).
  In the latter run peak RSS went from 572,203,008 to 1,268,871,168 bytes.
  With the CPU optimization and the same budget, the [next run](https://github.com/t-koba/kotoha/actions/runs/51920882278)
  took **18,074 ms**, with peak RSS going from 556,359,680 to 1,250,111,488
  bytes. This is one optimized run on a hosted emulator, not a controlled
  estimate of the speedup. RSS includes Flutter, the test harness and shared
  pages. The difference
  is not the model’s memory requirement: the previous high can mask
  allocations, and other activity can raise it. These totals do not isolate
  verification, loading or computation costs.
  Use these observations for the short x86_64 emulator smoke only. Collect
  arm64 evidence before making phone-speed, memory, thermal or battery claims.

## Android compiler-rt

The exact schema-7 Android evidence inventory from CI run `52627991676` on
published SHA `d716e73f489f36394508f163300214c18a74bc97` matches the four
selected NDK archives for both packaged ABIs to the r28c prebuilts by Git
blob identity; the exact digests and blob IDs are in the [distribution
evidence](distribution_evidence.md). This confirms the source identity
and digest of each complete archive, including `libc++_static.a`; it does not
attribute every extracted object to a particular patched source or establish
which functions survive section collection in the packaged runtime.

Earlier member inspection found Android Clang 19.0.1 build 13624864 identifiers
in the selected builtins, unwind and `libc++abi.a` archive bytes. Five selected
builtin C objects carried that compiler comment; eight assembly helpers did
not (`experiments/1b6387ca778548938f11938c855685c3`,
`d57f4d8c857047b3a1b778abd2e0ff79`, `6c3cb972f3b1430a9029daa0e3892390`,
`2b8faf939ed548579ac8bb66681d9f97`). These comments are build clues, not
per-object source or command attestation.

Build 13624864's [runtime recipe](https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/do_build.py#1139)
uses the LLVM toolchain for builtins, unwind and device libc++/libc++abi;
[NDK packaging](https://android.googlesource.com/platform/ndk/+/refs/tags/ndk-r28c/ndk/checkbuild.py#513)
takes the Linux prebuilt runtimes. This supports a Clang build independently
of GCC, not per-object command attestation or proof for a future release link.

The APK inventory identifies four builtins on both ABIs: `comparetf2.c.o`, `divti3.c.o`,
`emutls.c.o` and `udivmodti4.c.o`. Arm64 also extracts `aarch64.c.o` and eight
`outline_atomic_*.S.o` helpers (cas, ldadd and swp). The pinned LLVM base's
[build rules](https://github.com/llvm/llvm-project/blob/3b5e7c83a6e226d5bd7ed2e9b67449b64812074c/compiler-rt/lib/builtins/CMakeLists.txt#L560-L601)
map these to the four same-named C files, `cpu_model/aarch64.c` and
`aarch64/lse.S`. All six upstream base candidates carry Apache-2.0 WITH
LLVM-exception. These are source candidates, not a reconstruction of the
patched NDK or a claim that all extracted code survives linking.

The r28c prebuilt's [source manifest](https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+/refs/tags/ndk-r28c/clang-r530567e/clang_source_info.md)
pins that LLVM base and lists the downstream patches. An Android NDK
[issue clarification](https://github.com/android/ndk/issues/1894#issuecomment-1583219147)
says the source-info file covers the whole toolchain, not only Clang; a
[follow-up](https://github.com/android/ndk/issues/1894#issuecomment-1583217184)
points to the pinned [`PATCHES.json`](https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/patches/PATCHES.json)
and source-manager instructions for reconstructing the patches. This resolves
manifest scope for the LLVM runtime family. It does not attest which patched
source/header inputs or build options produced each archive member; this is a
reproducibility-evidence limitation. The exact installed source-info lists 51
downstream patch links (`vcs-read/0d3ed52dfb9d492a93448913f9a12dfe`,
`experiments/8071cabf281844fe80e7d651ce3779e2`). At pinned
`toolchain/llvm_android` revision `e727bfb014bd436f581a66a450c939a6983a1fc3`,
`source_manager.py` writes `clang_source_info.md` from
`PatchInfo.applied_patches`; its parser adds entries only from the patch
manager's “applied successfully” section (`mizu-fetch/b69eae1ad996f075c9483dbce476a3576f787bd8aaa911821eefb619ce4c0c27`,
`experiments/4a35c815ce324011bb28c275c1a27bec`). Thus patch 933's entry in the
exact installed source-info is evidence that it was successfully applied in
the NDK toolchain source setup. The separately captured patch manifest remains
metadata/path evidence only and cannot establish application by itself
(`vcs-read/b4ba9b5fb6b946e0ae51f4414375e26c`).

In the pinned LLVM base, `aarch64_SOURCES` includes `cpu_model/aarch64.c`; its
Android branch includes `aarch64/hwcap.inc` and `aarch64/fmv/android.inc`.
[Patch 933](https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/patches/cherry/933d6be8e8c4a81f6409f4daaf704e7f363c6508.patch) has a six-file diff; its Android hunks change feature initialization in `fmv/android.inc` and add HWCAP2 definitions in `hwcap.inc` (`experiments/465c5f8d97bb4941b37457b6a32d98c3`,
`1c7d7c2137704d049920ea6f5ab3fe8e`, `2f55d76f18dc485bbd6c54e3f9b55919`,
`178d0536ddc64c01ab600e48745be2ca`). This establishes source-setup patch
application, not exact object inputs or compile flags. The exact API 35 arm64
membership-only probe (run `52663394546`, published SHA
`39a0480656564d2ded17d973ea355d925a71d4bd`) binds
`libclang_rt.builtins-aarch64-android.a` to its NDK-relative package path and
archive SHA-256 `9c94855d5c2e6db3797dc4b45fc4122927bd508944ac8ca4f4519c68a58f2ab1`.
Its member-debug report binds `aarch64.c.o` to 6,256 bytes and SHA-256
`84a4fb6ce9f96bb65d15cacc58b9486d5121a6faa4865a7334baef8ee2d842e9`, but
records zero DWARF compile units, line tables, and line-table MD5s
(`vcs-read/68104c9dbd1b4509a00e2a975d930b03`). The same run's pinned NDK
patch manifest records patch 933 as 12,960 bytes, SHA-256
`67b6df44c2b7c3d766815c1af4615c1ab03622da850d37cc61440d5195111156`, with
six changed paths including Android `fmv/android.inc` and `hwcap.inc`.
The available evidence therefore establishes archive/member identity and patch
application in source setup, but not that those exact post-patch source/header
bytes or any specific compiler options produced the member. The probe's
compiler-read records concern its own build, not the NDK's prebuilt archive.
Per-object source/options attribution remains incomplete, but is not an
independent `dependency_policy.json` requirement. The outstanding release
gates are complete runtime dependency and applicable terms/notice closure,
distribution scope, platform resolution/support and release acceptance; the
evidence APK is not a consumer release. The same
manifest lists the compiler-rt getauxval patch to
`aarch64/sme-abi-init.c`; `sme-abi-init.c.o` is absent from the earlier
inventory's 13 named builtins extractions. It also lists [libc++ regex](https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/patches/cherry/e9adcc488f96a9f2b8c4344f5e3c7ca6639b9562.patch)
and [diagnostic](https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/patches/cherry/f886dfed3ae6cf70827cedc8d8aefde6250a239b.patch)
header patches to `libcxx/include/regex` and `libcxx/include/__config`, plus a
[libc++abi CMake patch](https://android.googlesource.com/toolchain/llvm_android/+/e727bfb014bd436f581a66a450c939a6983a1fc3/patches/move-cxa-demangle-into-libcxxdemangle.patch)
for an optional separate demangler. That patch adds
`LIBCXXABI_STATIC_DEMANGLE_LIBRARY`, default `OFF`; the NDK build's option
value is not attested (`experiments/1331eef760e24be0950123088ebabdac`). The
inventory names `regex.cpp.o` from `libc++_static.a` and
`cxa_demangle.cpp.o` from `libc++abi.a` as extracted. The schema-7 blob match
attests their complete containing archives, not the exact patched source/header
inputs or downstream build options. The full dependency, notice and
release-rights review also remains open; this is not a distributable route. Two origins matter for binary delivery:

- [udivmodti4.c](https://github.com/llvm/llvm-project/blob/3b5e7c83a6e226d5bd7ed2e9b67449b64812074c/compiler-rt/lib/builtins/udivmodti4.c#L19-L95)
  credits an adjusted libdivide fallback, used on Arm64 rather than the x86_64
  assembly branch. [libdivide](https://github.com/ridiculousfish/libdivide/blob/v3.0/libdivide.h#L341-L365)
  (ridiculous_fish and Kim Walisch) in turn credits the Hacker’s Delight
  `divlu.c` example. Use the [Boost 1.0 option](https://github.com/ridiculousfish/libdivide/blob/v3.0/LICENSE.txt):
  the notice condition excludes solely machine-executable object code. The
  tag documents the credited routine, not an exact revision named by LLVM.
- [lse.S](https://github.com/llvm/llvm-project/blob/3b5e7c83a6e226d5bd7ed2e9b67449b64812074c/compiler-rt/lib/builtins/aarch64/lse.S)
  is ported from [libgcc code contributed by Linaro](https://github.com/gcc-mirror/gcc/blob/33befddcb849235353dc263db1c7d07dc15c9faa/libgcc/config/aarch64/lse.S),
  but the selected LLVM source is not left under an inferred GCC exception.
  LLVM review [D91156](https://reviews.llvm.org/D91156?id=309028) records that
  the port was paused for licensing clarification; on 2020-11-17, the original
  GCC author `rth7680`, writing on behalf of Linaro, acknowledged the relicense.
  The port was then committed as
  [a4ac434](https://github.com/llvm/llvm-project/commit/a4ac434c47434d80bca54bab96f295ed4e972cc6).
  Later, LLVM commit
  [4bb2416](https://github.com/llvm/llvm-project/commit/4bb2416d42eb593c44bbeb765e1b8641a58f853c),
  reviewed by Sebastian Pop and MaskRay, explicitly says the additional `_sync`
  adaptation from Pop's GCC code was relicensed with permission for
  compiler-rt. The exact NDK-pinned LLVM file bears the
  `Apache-2.0 WITH LLVM-exception` header. This resolves the source-license
  uncertainty for this selected `lse.S` version; it is not a generic grant for
  other GCC-derived code.

  The archive match does not map exact NDK `outline_atomic_*.S.o` object bytes
  to that source file or downstream patches, attest every extracted
  member-to-source mapping or a future release link. Keep the full runtime
  dependency, applicable terms/notices and distribution-scope gates open; do
  not infer that the source/archive evidence permits distribution of compiler
  intermediates.

## Decision

Keep the manual workspace and the limited Android local route. The app retains
Flutter's minSdk and manual-workspace ABIs, while the native runtime is built
only for API 35 `arm64-v8a` and `x86_64`; the API/64-bit-ABI probe gates both
plugin registration and the app's translation policy. On supported devices the
app offers only user-supplied PLaMo for English ↔ Japanese, with per-session
terms review and separate runtime consent. Generated output remains in memory
until explicit save and requires user review. The model is not bundled or
redistributed. Existing import, consent and app-route evidence covers one API
35 emulator and AOSP provider; it does not establish broad device performance,
provider behavior or physical-device installation.

F01 remains a finite, direction-specific diagnostic, not a quality verdict or
all-cases threshold. Its observations support review warnings but do not make a
general quality claim. English → Kannada remains outside documented model
coverage, and no requested variety, dialect, script or register has been
assessed. See the [translation-quality screen](translation_quality_screen.md).

The dependency policy does not require per-object NDK source/patch
reconstruction as a separate gate. For bundled and linked dependencies it
requires source and digest, full applicable terms and notices, distribution
scope, and a complete release dependency closure; platform-provided runtimes
also need provider, linkage, redistribution, terms and approval evidence. The
selected NDK archives are pinned to exact r28c tree entries, but the complete
Android runtime/platform dependency and notice closure, distribution scope,
consumer-device performance and accessibility acceptance remain unestablished.
The product route does not imply release approval or distribution rights; keep
those release gates closed until evidence is bound to the exact artifact.
