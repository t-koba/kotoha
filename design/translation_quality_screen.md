# PLaMo per-language quality screen

This is a developer-only measurement protocol, not model adoption, a product capability, or a user-facing quality claim. The candidate remains unadopted; no normal product build enables inference. No product dependency is added.

## Evaluation inputs

- **Model:** `pfnet/plamo-3-translate-0.8b-GGUF@437115d67f543bcf630eac1cdc0735f8cdee4b2e`, exact `Q4_K_M` file SHA-256 `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`. The English and Japanese license files are separately pinned as `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` and `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a`.
- **Reference set:** `google/wmt24pp@fd7405c06494bc66a57b25f55d217a72f96e60dc`, pinned file digests in `tools/engine_probe/model/wmt24pp_fixtures.json`. The repository declares Apache-2.0. See Deutsch et al., [arXiv:2502.12404](https://arxiv.org/abs/2502.12404). `target` is the professional post-edit reference; rows marked `is_bad_source=true` are excluded.
- **Directions:** `en→ja_JP`, `en→gu_IN`, `en→kn_IN`, and `en→ml_IN`. Gujarati, Kannada, and Malayalam are the chosen lower-resource stratum, not an official WMT tier. Each file has one canary plus 37 bad-source rows. Select 25 valid rows from each of literary, news, social, and speech, ordered by SHA-256 of the decimal UTF-8 `segment_id`; that yields 100 rows per direction. The common selected-ID digest is `e8b85d24ec89e691901d44fca8dc764c45e9a4528080a9b4050dd93bdb2f6b44`. The canary is run only as a sentinel and is never scored.

## Runtime and scoring

The Dart preparer uses the product's `translationChunkParts()` and 300 UTF-16-code-unit default, and builds each prompt with `PlamoPrompting`/PFML3 for English source and the target language. Form, context, glossary, and translation history are empty. Chunk outputs are reassembled with the product chunk separators. Generation uses the pinned `ggml-org/llama.cpp@22d68b8ac3be9f81121b52268de6a8d094dacc07` CPU closure through Kotoha's native C API: one compute thread, greedy sampling, 128 output tokens, and the product stop strings. Greedy decoding is deterministic; there is no random seed. Benchmark `input_snapshot` values are correlation IDs, not document-state provenance.

The primary metric is SacreBLEU `2.5.1` chrF++ with `char_order=6`, `word_order=2`, `beta=2`, `lowercase=false`, `whitespace=false`, and `eps_smoothing=false`. Report every direction and domain separately. Every selected segment and every chunk must produce nonempty output and a successful terminal job; missing, failed, or truncated chunks remain visible and make the run incomplete. Scores over complete rows in an incomplete run are descriptive only, not a pass.

This is a developer-only Linux host harness for the same Kotoha native runtime and generation settings. It directly registers the pinned local model bytes; it does **not** qualify the Android UI, user-package import/consent route, or target-device behavior. It makes no latency, memory, human-quality, or untested-language claim.

The direct-reference baseline is not a noninferiority pass. The official released MTME system outputs have not been obtained and aligned to these rows. Until exact released outputs and source alignment are available, the `−3 chrF++` paired-bootstrap comparison remains unset; vendor aggregates and unrelated smoke text are not substitutes.

## Evaluation scope and execution

The operator has confirmed that this use is a personal, noncommercial project under the general grant in Article 3(1), that Article 3(3)'s commercial-use conditions do not apply, and has explicitly authorized this pinned evaluation on an ephemeral GitHub-hosted runner. The model and generated translations are not bundled or redistributed; reassess the basis if Kotoha is sold or used in a business.

`.github/workflows/plamo-quality.yml` is manual-only and checks the exact pinned English license digest before acquiring benchmark data or weights. The Android evidence workflow keeps ordinary calls synthetic-only; a deliberate manual dispatch runs its pinned consumer smoke. Both workflows retain only bounded sanitized summaries, not model weights or generated translation text.

Weights and reference files are downloaded only into the ephemeral runner, verified against the pins, and removed after the run. The uploaded seven-day report contains aggregate scores, public segment IDs for incomplete rows, and a canary exact-reference-match sentinel plus output hash, but no source/reference text or generated translations. The canary is never scored or treated as evidence of quality. Inference itself reads local files and does not fetch model data or call a network service. The benchmark never changes the app's default inference state.
