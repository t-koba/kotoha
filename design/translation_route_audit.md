# Translation-route audit

## Current product state

Kotoha provides a manual text workspace: users enter or import text, edit separate translation fields, and copy or export content. The Android translation adapter remains an opt-in evidence prototype; the app root does not supply a deployment-pinned prompt map, and no model package is admitted to a user-facing translation route. A dedicated Android flow now reviews and stores the pinned PLaMo 3 Translate 0.8B distribution as a user-local package; this is not runtime or quality evidence.

## Selected candidate: PLaMo 3 Translate 0.8B (not adopted)

The operator selected PLaMo 3 Translate 0.8B as the first candidate. The developer fixture manifest pins `pfnet/plamo-3-translate-0.8b-GGUF@437115d67f543bcf630eac1cdc0735f8cdee4b2e`, the Q4_K_M GGUF (SHA-256 `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`), and English/Japanese Community License files (SHA-256 `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` and `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a`). These are separately acquired inputs, not repository assets or bundled weights. The developer smoke requires explicit per-invocation acceptance of the pinned English license bytes and verifies the other pinned fixture; this does not create publisher authentication or product consent.

The operator's stated intent is personal use without bundling or redistribution. That is an operational position, not an independent legal determination. The import binds the selected PLaMo and English/Japanese license bytes to explicit terms acceptance, preserves `user_local` provenance without a signature or publisher authentication, and uses the shared package review/storage flow. Connecting that record to a user-facing translation route remains gated on actual quality and runtime evidence (`wi_75b6ef2629bce57a23afb211c371d343`).

## Evidence and remaining gates

CI on development SHA `2e0ef4710a49ecc43f9eb5c2476ead065fb148cd` passed the opt-in Android evidence-runtime check (run `159299402196`). It exercised the API-35 x86_64 emulator; it is evidence for that exact debug/test path, not arm64 device performance, a released artifact, package admission, or a quality claim. The local probe in `tools/engine_probe/plamo_smoke.py` is likewise a load-and-output smoke test, not a per-language quality evaluation.

The following gates remain open before any automatic-translation route can be adopted or enabled:

- **User-local package and consent:** implement and review the exact-byte import, license display/acceptance, copy and provenance path; do not bundle or automatically acquire weights.
- **Consumer admission:** verify the selected package, terms and model digests through the actual product consumer, keep the runtime grant job-scoped, and prove cancellation, lifecycle, resource and no-network behavior. The opt-in consumer remains separate from ordinary release builds (`wi_ec12bfd8cfbbb43a3a3fdf07e8d33aa1`).
- **Native notices and route rights:** establish the selected runtime/member notice inventory and deployment-specific permissions; do not infer rights from a model name or the operator's personal-use statement.
- **Quality:** the official WMT24++ reference sample for `en→ja_JP`, `en→gu_IN`, `en→kn_IN`, and `en→ml_IN` is pinned in `wi_5e0570ef4afd2eae0d6c17267b1317e9`; product-path PLaMo outputs and a paired comparison with exact MTME system outputs are not yet established. The smoke test is not a substitute; no per-language score, quality pass, or broad language claim is established.
- **Device performance:** collect arm64 evidence before making phone-speed, memory, thermal, or battery claims. x86_64 emulator results do not establish these properties.

## Retired candidate

Hy-MT3-1.8B is retired from consideration for the first route; no further weights will be acquired for it. Its candidate-only vocabulary workflow, audit helper, fixture and CMake target are removed. Earlier candidate decisions remain in repository history, and developer-engine evidence is archived in `design/archive/engine_probe.md`; neither is current route evidence or a basis for claims about model quality, rights, product admission, or device performance.

## Decision

Keep the manual workspace as the shipped behavior. PLaMo is the selected but unadopted candidate, and automatic translation remains disabled until the product package, consent, consumer, rights, notice, offline, quality and device-evidence gates are resolved. The route prototype must not be described as a released or user-ready translation feature.
