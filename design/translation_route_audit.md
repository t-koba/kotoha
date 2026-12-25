# Translation-route audit

## Current product state

Kotoha ships a manual text workspace: users enter or import text, edit separate translation fields, and copy or export content. The Android translation adapter remains an opt-in evidence prototype. The app root supplies no deployment-pinned prompt map, no model is approved for product use, and normal builds do not enable inference.

The evidence workflow has now exercised a real PLaMo model through the app route on an API 35 emulator: a separately stored test package is admitted by the test's `ModelTermsImport` path, a job-scoped runtime grant is used by `AndroidEvidenceTranslation` and the native method channel, and the resulting Japanese text appears editable in the workspace. The test injects a prompt map and accepts terms through test callbacks; this is runtime-route evidence, not a user-facing product route or model adoption.

## Selected candidate: PLaMo 3 Translate 0.8B (not adopted)

The operator selected PLaMo 3 Translate 0.8B as the first evaluation candidate. The developer fixture manifest pins `pfnet/plamo-3-translate-0.8b-GGUF@437115d67f543bcf630eac1cdc0735f8cdee4b2e`, the Q4_K_M GGUF (SHA-256 `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`), and English/Japanese Community License files (SHA-256 `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` and `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a`). These are separately acquired inputs, not repository assets or bundled weights. The developer smoke requires explicit per-invocation acceptance of the pinned English license bytes and verifies the other pinned fixture; this does not create publisher authentication or product consent.

The operator confirms that this evaluation is a personal, noncommercial use of their project under Article 3(1), that Article 3(3)'s commercial-use conditions do not apply, and that no separate PFN permission is claimed. The operator explicitly authorizes this pinned evaluation on an ephemeral GitHub-hosted runner. Model weights and generated translations are not bundled or redistributed; reassess the basis if Kotoha is sold or used in a business. This records the operator's stated scope, not publisher authentication or a distribution grant. The import binds the selected PLaMo and English/Japanese license bytes to explicit terms acceptance, preserves `user_local` provenance without a signature or publisher authentication, and uses the shared package review/storage flow. The test-only app route described below is now verified, but product admission remains blocked on model choice, quality, rights, and the deployment's fail-closed policy.

## Evidence and remaining gates

Ordinary published pushes keep `run_plamo_inference=false` and exercise only synthetic lifecycle coverage. The input-free workflow wrapper is dispatched explicitly with the pinned English-license digest, `run_plamo_inference=true`, and import-only disabled.

Explicit-inference run `51768510679` on SHA `7a4409f91e58177e6b55f10bb6fd69e00f876015` succeeded. Its retained instrumentation summary reports `testRealPlamoTranslatesOnEmulator` passed 1/1 (`vcs-read/fb848ccd957b4298b76f56e47de583ce`); the successful job log also shows the app-route integration test ran to completion (`vcs-read/942616bdad204f96878d073cb95d3fac`). The route test (`integration_test/plamo_translation_route_test.dart`) verifies a stored user-local package, obtains test terms acceptance and a runtime-use grant, injects the pinned PLaMo prompting into `TextWorkspacePage`, invokes the real per-card translate action, requires nonempty Japanese output, edits that result, and deletes the temporary package (`commands/fb20d899ed3e44598dbd31f9eb28a3ee`). The test does not automate the operating system's document picker or exercise the production app-root prompt map. The route/runtime source paths are unchanged through current published SHA `cf771544b21e0d7368cca5de7af9f685f7b49b1c`; no exact current-head inference rerun was performed (source review: `commands/b6efb6265b024685814cc3f6134440e3`, `commands/93365b94770f4b588a58c56bfeb70e07`). This evidence does not establish quality, arm64 performance, a released artifact, or product admission.

A separate selected-folder import-only run `51784639824` passed its import-flow test 1/1; it is import evidence only, not inference or automated DocumentsUI evidence. Earlier exact run `51590807123` on SHA `655ffe054c642ed7d47fa32deaa48585bfcef239` passed a native case and a two-prompt emulator smoke (`vcs-read/44e833bb570c4d16820b05f5020de580`). That smoke used a test storage fixture, not the user-local app route. The Linux host probe in `tools/engine_probe/plamo_smoke.py` is likewise a load-and-output smoke test, not a per-language quality evaluation.

The following gates remain open before any automatic-translation route can be adopted or enabled:

- **Product model and prompt policy:** the explicit app route uses test-injected prompting. No product model is approved and the app-root deployment map remains empty; keep the normal route disabled until a product model choice and its pinned prompting configuration are approved.
- **User-facing package and consent:** the test route starts from a stored package and uses test acceptance callbacks. The separate import-only test does not prove a real operating-system picker or user-facing acceptance ceremony. Keep package terms, integrity, provenance and runtime authorization checks fail-closed.
- **Native notices and route rights:** the operator-confirmed scope covers this noncommercial evaluation, not distribution. Establish the selected runtime/member notice inventory and any permissions required for a user-facing route; do not infer redistribution rights from the model name or evaluation authorization.
- **Quality:** the official WMT24++ reference sample for `en→ja_JP`, `en→gu_IN`, `en→kn_IN`, and `en→ml_IN` is pinned in `wi_5e0570ef4afd2eae0d6c17267b1317e9`. No complete dataset-aligned Android product-path scores or paired comparison with exact MTME system outputs are established. The two-prompt smoke is not a substitute; no per-language score, quality pass, or broad language claim is established.
- **Device performance:** collect arm64 evidence before making phone-speed, memory, thermal, or battery claims. x86_64 emulator results do not establish these properties.

## Retired candidate

Hy-MT3-1.8B is retired from consideration for the first route; no further weights will be acquired for it. Its candidate-only vocabulary workflow, audit helper, fixture and CMake target are removed. Earlier candidate decisions remain in repository history, and developer-engine evidence is archived in `design/archive/engine_probe.md`; neither is current route evidence or a basis for claims about model quality, rights, product admission, or device performance.

## Decision

Keep the manual workspace as the shipped behavior. PLaMo remains a selected but unadopted evaluation candidate. The real-weight Android app route is proven only in the explicit evidence workflow with test-injected prompting and package/terms setup; automatic translation remains disabled until product model approval, user-facing package/consent, rights, quality, offline, and device-evidence gates are resolved.
