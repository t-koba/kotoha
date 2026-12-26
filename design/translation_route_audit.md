# Translation-route audit

## Current product state

Kotoha ships a manual text workspace: users enter or import text, edit separate translation fields, and copy or export content. The Android translation adapter remains an opt-in evidence prototype. The operator has selected PLaMo 3 Translate 0.8B Q4_K_M for personal use, but the app root supplies no deployment-pinned prompt map and ordinary Android builds omit the native runtime; user-facing automatic translation is not enabled. The evidence adapter carries an explicit, deployment-configurable generation budget on each job (defaults 2048/128/8); this does not establish model support or enable the production route. See the Android evidence generation budget in the README for overrides.

The evidence workflow has now exercised a real PLaMo model through the app route on an API 35 emulator: a separately stored test package is admitted by the test's `ModelTermsImport` path, a job-scoped runtime grant is used by `AndroidEvidenceTranslation` and the native method channel, and the resulting Japanese text appears editable in the workspace. The test injects a prompt map and accepts terms through test callbacks; this is runtime-route feasibility evidence, not proof of a configured user-facing product route.

## Selected personal-use model: PLaMo 3 Translate 0.8B

The operator selected PLaMo 3 Translate 0.8B Q4_K_M as Kotoha's personal-use product model. Users supply the package locally; Kotoha does not bundle or redistribute the model, and no alternate model is approved or needed. The developer fixture manifest pins `pfnet/plamo-3-translate-0.8b-GGUF@437115d67f543bcf630eac1cdc0735f8cdee4b2e`, the Q4_K_M GGUF (SHA-256 `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`), and English/Japanese Community License files (SHA-256 `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` and `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a`). These are separately acquired inputs, not repository assets or bundled weights. The developer smoke requires explicit per-invocation acceptance of the pinned English license bytes and verifies the other pinned fixture; this does not create publisher authentication or product consent.

The operator confirms that this is personal, noncommercial use of their project under Article 3(1), that Article 3(3)'s commercial-use conditions do not apply, and explicitly authorizes this pinned evaluation on an ephemeral GitHub-hosted runner. The operator does not claim separate PFN permission. The model weights and generated translations are not bundled or redistributed; reassess the use basis if Kotoha is sold or used in a business. This records the operator's stated scope, not publisher authentication or a distribution grant. The import binds the selected PLaMo and English/Japanese license bytes to explicit terms acceptance, preserves `user_local` provenance without a signature or publisher authentication, and uses the shared package review/storage flow. The test-only app route described below is verified; the personal-use model choice is settled, but product admission remains blocked on deployment prompting, user-facing package/consent, selected-runtime notices and distribution basis, offline behavior, and complete per-language quality evidence.

## Evidence and remaining gates

Ordinary published pushes keep `run_plamo_inference=false` and exercise only synthetic lifecycle coverage. The input-free workflow wrapper is dispatched explicitly with the pinned English-license digest, `run_plamo_inference=true`, and import-only disabled.

PLaMo workflow run `51833790494` on SHA `eba1e3238e2fdb6650f14c4d83ec74770ddbe51d` succeeded (`vcs-read/62b767c172294912954f01e197618f39`; retained job log `vcs-read/ca9d76f087d5415a8d4e020749727d63`). It used test callbacks for acceptance and runtime permission. That result does not cover the current UI handoff. Both Android integrations now open the stored package in the workspace, accept the rechecked terms and grant translation permission separately. The inference test additionally invokes the per-card action, requires Japanese output and edits it. Both remove the temporary package. Prompting remains test-injected; this is not production admission or a quality or device-performance measurement.

A separate selected-folder import-only run `51784639824` passed its import-flow test 1/1; it is import evidence only, not inference or automated DocumentsUI evidence. Earlier exact run `51590807123` on SHA `655ffe054c642ed7d47fa32deaa48585bfcef239` passed a native case and a two-prompt emulator smoke (`vcs-read/44e833bb570c4d16820b05f5020de580`). That smoke used a test storage fixture, not the user-local app route. The Linux host probe in `tools/engine_probe/plamo_smoke.py` is likewise a load-and-output smoke test, not a per-language quality evaluation.

The following gates remain open before the production automatic-translation route can be enabled:

- **Product model and prompt policy:** the operator's PLaMo choice is settled. The importer declares model id `plamo-3-translate-0.8b`, but the explicit app route still uses test-injected prompting and the app-root deployment map is empty. Per-job generation budgets now have documented deployment defaults and build-time overrides, while the native runtime owns tokenization and context clamping. Keep the normal route disabled until the app pins this model's prompt policy and an ordinary Android build contains the selected runtime; budget configuration or a prompt-map entry alone is not runtime admission.
- **User-facing package and consent:** the stored-package workspace handoff needs real-package validation. The separate import-only test does not prove a real operating-system picker or user-facing acceptance ceremony. Keep package terms, integrity, provenance and runtime authorization checks fail-closed.
- **Native notices and route rights:** the selected source archive is pinned to
  `ggml-org/llama.cpp@22d68b8ac3be9f81121b52268de6a8d094dacc07` with SHA-256
  `b076a0dadd967e4aae2c33cfe3cbd4d73d1937182b52198ceceb7280d0dd2dc5`. Its
  exact upstream top-level `LICENSE` is MIT (fetch receipt
  `9be39e6debd78777cad228b853a0ca47b371ce9257c7937d2132c9b0d7de51f1`).
  Kotoha’s CMake path pins that archive and disables non-CPU acceleration,
  OpenMP, BLAS, and other optional backends; the ordinary Android path returns
  before creating the runtime, while the opt-in evidence target links llama.cpp
  plus Android system libraries. The Flutter app declares
  `assets/licenses/llama.cpp-MIT.txt` in `pubspec.yaml` and registers it as
  `llama.cpp MIT license` through `LicenseRegistry`; its SHA-256
  `94f29bbed6a22c35b992c5c6ebf0e7c92f13b836b90f36f461c9cf2f0f1d010d` matches
  the pinned upstream `LICENSE`. The exact unsigned CI APK manifest for SHA
  `91a719086a26ee10f35b122a0a187ff27be524cb` records `libapp.so`,
  `libdartjni.so`, `libflutter.so`, and `libsodium.so` for three ABIs, but no
  `libkotoha_android_runtime.so` (`vcs-read/0a0be70641a048bba82a18ddfea99c37`;
  APK SHA-256 `5e328e456c69dad7a69eaf2e327429cf2136c060a1ecd8cecf3481daafc3843c`).
  This CI-only APK also lists the llama.cpp notice asset; it establishes
  membership only for that ordinary APK. The separate opt-in evidence APK on
  SHA `102a3ad390aa307b26162d649993fc949d6444e6` (run `51848317220`) now has
  a retained metadata-only inventory listing `libkotoha_android_runtime.so`
  for `arm64-v8a` and `x86_64` plus selected native-library and Flutter
  license-asset hashes (`vcs-read/3b3233f68e6a42f2843654deaf1ca5c5`). Its only
  sanitized instrumentation case is the native failure/cancel/teardown-order
  test, not model inference (`vcs-read/8ba9388b21014da38c92c827a3289064`). This
  is membership evidence for that opt-in debug APK, not a consumer release,
  and does not establish complete selected-runtime dependency/notice closure,
  notice applicability, or distribution rights; see the
  [distribution evidence note](distribution_evidence.md) for the exact
  inventory and its limits. Keep the production runtime and
  user-facing route disabled until complete closure, applicable notices, and a
  distribution basis are established. The personal-use model choice and
  evaluation authorization do not establish runtime redistribution rights.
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
- **Quality:** the official WMT24++ reference sample for `en→ja_JP`, `en→gu_IN`, `en→kn_IN`, and `en→ml_IN` is pinned in `wi_5e0570ef4afd2eae0d6c17267b1317e9`. No complete dataset-aligned Android product-path scores or paired comparison with exact MTME system outputs are established. The two-prompt smoke is not a substitute; no per-language score, quality pass, or broad language claim is established.
- **Device performance:** collect arm64 evidence before making phone-speed, memory, thermal, or battery claims. x86_64 emulator results do not establish these properties.

## Retired candidate

Hy-MT3-1.8B is retired from consideration for the first route; no further weights will be acquired for it. Its candidate-only vocabulary workflow, audit helper, fixture and CMake target are removed. Earlier candidate decisions remain in repository history, and developer-engine evidence is archived in `design/archive/engine_probe.md`; neither is current route evidence or a basis for claims about model quality, rights, product admission, or device performance.

## Decision

Keep the manual workspace as the shipped behavior. PLaMo is the operator-selected personal-use model, supplied locally by its user and never bundled or redistributed by Kotoha; no alternate is needed. The real-weight Android app route is proven only in the explicit evidence workflow with test-injected prompting and package/terms setup. Automatic translation remains disabled until the product prompt map, user-facing package/consent path, selected-runtime notices/distribution basis, and offline behavior are resolved. Do not make per-language availability claims until the complete quality screen is accounted for, or device-performance claims without suitable device measurements.
