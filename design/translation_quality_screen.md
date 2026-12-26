# PLaMo per-language quality screen

This is a developer-only measurement protocol, not a product capability or a user-facing quality claim. The operator selected PLaMo 3 Translate 0.8B Q4_K_M for personal use; users supply the package locally, and Kotoha does not bundle or redistribute it. The choice does not enable the product route: the app-root prompting map is empty and ordinary Android builds omit the native runtime. No product dependency is added.

## Decision: keep all five measured directions disabled

No direction met the predeclared lower bound of −3 chrF++ points against the best released comparator. In particular, the Japanese → English point estimate is within that margin, but the uncertainty is too large to establish noninferiority.

### English source (WMT24++)

[Run 51891705563](https://github.com/t-koba/kotoha/actions/runs/51891705563) at `a58d6d88c95c8897b5cc488805a7d89c4561b1f8` completed **400/400** pinned examples with no runner errors. Every domain contributed 25 scored examples per direction. After bounded generation and split recovery, no example remained incomplete. This establishes coverage, not accuracy. The measured revision treated ASCII sentence punctuation inside words as a preferred cut. The current chunker requires a following separator for those cuts; the four English-source scores have not been remeasured.

The table shows chrF++ points from `plamo-quality-report-51891705563-1/plamo-quality-report.json` (76,273 bytes; file SHA-256 `7e8827474550a93a4bcfcff6dce90eb00e59e0c6fcbd285634d7cb5ea468313f`) and the paired comparison from `plamo-quality-comparison-51891705563-1/comparison.json` (78,361 bytes; file SHA-256 `cc9cd5c954d2a2a76931a7556955d6972ef03f8422abbada8c0c1a0340294696`). The last two columns are PLaMo minus the best released system and the one-sided 95% lower bound on that difference. All four bounds fall below the predeclared −3 point threshold.

| From English to | Literary | News | Social | Speech | Pooled | Best released | Difference | Lower bound |
|---|---:|---:|---:|---:|---:|---|---:|---:|
| Japanese | 26.30 | 35.16 | 33.18 | 26.80 | 30.91 | DeepL 34.78 | −3.87 | −9.09 |
| Gujarati | 43.88 | 47.28 | 47.22 | 51.95 | 48.26 | Google 52.38 | −4.12 | −5.27 |
| Kannada | 1.13 | 1.23 | 7.13 | 0.96 | 1.64 | Google 58.13 | −56.49 | −58.81 |
| Malayalam | 46.43 | 46.04 | 44.50 | 46.39 | 46.14 | Microsoft 52.47 | −6.33 | −7.66 |

**Kannada is outside the model’s documented coverage.** The [pinned GGUF language table](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF/blob/437115d67f543bcf630eac1cdc0735f8cdee4b2e/README.md#supported-languages) lists `en`, `ja`, `gu` and `ml`, but not `kn`. The benchmark maps `en-kn_IN` to PFML3 output `lang=kn` for both initial and retry prompts. A well-formed code does not establish model support. Keep these 100 examples in the fixed baseline as an out-of-coverage result, not a product direction. For example, literary segment 793 had 691 candidate and 722 reference character unigrams, only six matches and no matching bigram. The text-free statistics cannot identify the generated language.

Compare systems within a direction, not raw scores across scripts or datasets.

## Japanese → English: independent WMT23 screen

[Run 51914443240](https://github.com/t-koba/kotoha/actions/runs/51914443240) at `bdf9d4de9b95a3e8ca4ec6adae8323f821f59ec3` completed **100/100** examples (101 chunks, no retry splits or runner errors). In `plamo-quality-ja-en-51914443240-1/ja-en.json`, PLaMo scored **49.24** pooled versus **51.80** for GPT4-5shot, the best of 17 submissions. The difference was **−2.56**, with a one-sided 95% lower bound of **−4.25**. Domain scores were 48.75 (ad), 48.93 (ec), 46.26 (news), 52.05 (qa) and 50.82 (user_review). These are host results, not Android or human assessments.

Manual `plamo-quality.yml` dispatch defaults to `ja-en`, one complete run. Keep domain and range inputs at their defaults. Select `all` explicitly for the four WMT24++ directions. Push checks never run inference.

Use the [official WMT23 general translation submissions](https://github.com/wmt-conference/wmt23-news-systems/tree/460aa1ca168816b6438e38d3c4ee6026099a4db4) (`xml/wmttest2023.ja-en.all.xml`, SHA-256 `ed25056af609891111a7ee2e60d4b1c7a5309f7bff06bf5f5b16e2d89d040e56`) only as a temporary evaluation input. No redistribution license is assumed. Keep IDs as zero-based selection ordinals, sufficient statistics, failure codes, comparison and provenance, not model bytes, corpus text or translations.

For each of `ad`, `ec`, `news`, `qa`, `user_review` in that order, take the 20 documents with lowest SHA-256 of UTF-8 document ID. Within each take the segment with lowest SHA-256 of UTF-8 `document ID<TAB>segment ID`. The ordered keys joined by LF without final LF hash to `15b50d0e21e658e0e8e91eaa2d61546b19ea86cd64b1db6d383945063d6f6606`. This gives equal sample counts by domain without repeated documents.

Use Japanese source, English target and the same runtime, recovery and chrF++ settings below. Require all 100 results and no runner errors before scoring against `refA`; this release has no WMT24++ canary. Compare against all 17 submitted machine outputs on exactly these segments. Apply the same paired gate (10,000 replicates, seed 42, **20** draws per domain in selection order, reselect best system each draw, one-sided 95% lower bound ≥ −3). Do not compare absolute scores with WMT24++, infer unseen training data, or equate a pass against this older field with human acceptance or product availability.

## English-source evaluation inputs

- **Model:** `pfnet/plamo-3-translate-0.8b-GGUF@437115d67f543bcf630eac1cdc0735f8cdee4b2e`, exact `Q4_K_M` file SHA-256 `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`. The English and Japanese license files are separately pinned as `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` and `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a`.
- **Reference set:** `google/wmt24pp@fd7405c06494bc66a57b25f55d217a72f96e60dc`, pinned file digests in `tools/engine_probe/model/wmt24pp_fixtures.json`. The repository declares Apache-2.0. See Deutsch et al., [arXiv:2502.12404](https://arxiv.org/abs/2502.12404). `target` is the professional post-edit reference; rows marked `is_bad_source=true` are excluded.
- **Directions:** `en→ja_JP`, `en→gu_IN`, `en→kn_IN`, and `en→ml_IN`. Gujarati, Kannada, and Malayalam are the chosen lower-resource stratum, not an official WMT tier. Each file has one canary plus 37 bad-source rows. Select 25 valid rows from each of literary, news, social, and speech, ordered by SHA-256 of the decimal UTF-8 `segment_id`; that yields 100 rows per direction. The common selected-ID digest is `e8b85d24ec89e691901d44fca8dc764c45e9a4528080a9b4050dd93bdb2f6b44`. The canary is run only as a sentinel and is never scored.

## Runtime and scoring

The workspace and Dart preparer exclude whole whitespace graphemes at both ends of the source from inference. The editor restores them verbatim; the whitespace-insensitive screen scores the translated content. The Dart preparer uses the product's `translationChunkParts()` with a 300 UTF-16-code-unit limit and builds prompts with `PlamoPrompting`/PFML3 for English source and the target language. Form, context, glossary, and translation history are empty. If native inference reaches its output bound or produces invalid output, the probe uses the same product `halvedChunk()` split and prompt builder recursively, preserving separators before reassembly. Generation uses the pinned `ggml-org/llama.cpp@22d68b8ac3be9f81121b52268de6a8d094dacc07` CPU closure through Kotoha's native C API: one compute thread, greedy sampling, and the product stop strings. The quality harness supplies a per-job `generation_budget` policy (`max_prompt_tokens: 2048`, `minimum_output_tokens: 128`, `output_tokens_per_prompt_token: 8`). The runtime rejects prompts beyond the configured token cap, applies the output policy after exact prompt tokenization, clamps the result to model-reported context remaining after each prompt, and allows an explicit positive `max_output_tokens` to override the automatic output budget (also clamped to the remainder). The configured prompt bound, model-context limit and 64-KiB UTF-8 segment-output bound limit runaway generation; either output boundary triggers recursive splitting. The reusable context is sized to the largest segment's prompt plus derived budget, not the whole document or the model maximum. Greedy decoding uses no random seed. The Linux x64 measurement build selects fixed GGML SSE4.2, AVX, AVX2, FMA and F16C kernels (`-DKOTOHA_QUALITY_AVX2=ON`, off by default), rather than tuning to each host. Floating-point differences can change token choices; results are specific to the recorded runner digest and do not establish device behavior. Benchmark `input_snapshot` values are correlation IDs, not document-state provenance.

The primary metric is SacreBLEU `2.5.1` chrF++ with `char_order=6`, `word_order=2`, `beta=2`, `lowercase=false`, `whitespace=false`, and `eps_smoothing=false`. Complete original examples are reconstructed before per-order sufficient statistics are collected; the corpus score pools those statistics and never averages shard scores. A domain score requires all 25 selected samples and a nonempty canary; a direction score requires all four complete domains. A blank result after parsing any piece, including a retry child, makes the original chunk incomplete (`empty_chunk_output`); it cannot be hidden by neighboring text or separators. Missing chunks or failed ranges remain explicit with safe reason codes and never contribute statistics. An incomplete direction has no direction score and is not a quality pass.

This is a developer-only Linux host harness for the same Kotoha native runtime and generation settings. It directly registers pinned local model bytes; it does **not** qualify the Android UI, user-package import/consent route, or target-device behavior. It makes no latency, memory, human-quality, or untested-language claim.

## Paired automatic screen for WMT24++

The direct-reference baseline is retained separately. Once all four directions and canaries are complete, compare each direction to the **highest scoring released machine system on the same 100 examples**, not the best of all published systems. [MTME](https://github.com/google-research/mt-metrics-eval#WMT24-data) omits restricted outputs. The [archive](https://data.statmt.org/wmt26/mt-metrics-eval-v2.tgz) pinned by SHA-256 in `tools/engine_probe/mtme_compare.py` supplies Gemini-1.5-Flash, Gemini-1.5-Pro, Google, Microsoft and Yandex for all four directions, plus Aya23, CommandR-plus, DeepL and Unbabel-Tower70B for Japanese. Exclude human references `refA` and `posteditA`. Check all 998 source strings in order per direction, join validated shard IDs by domain and segment, and require complete comparator outputs and matching reference n-gram counts.

Draw 10,000 paired bootstrap replicates per direction (Python 3.12 `Random(42)`, 25 draws with replacement within each domain, in domain then numeric ID order). Pool chrF++ statistics and reselect the highest scoring released system on each draw of 100. Require the one-sided 95% percentile lower bound (500th smallest difference, PLaMo minus best released) to be at least −3 points **per direction**. Workflow success means the comparison ran, not that the model passed. This segment-level screen does not account for within-document dependence, establish training-set independence or measure human preference.

If aggregation or comparison fails, rerun the aggregate job while the original shard artifacts are retained (30 days). It reads all attempts of the current run and discovers other manual baseline runs at the exact same commit. Reports from a different commit cannot fill gaps.

To reproduce without inference, install `tools/engine_probe/requirements-quality.txt` and run `python tools/engine_probe/mtme_compare.py mt-metrics-eval-v2.tgz SHARD_DIRECTORY SOURCE_SHA comparison.json` on the raw text-free shard artifacts from one revision. The script fetches the pinned references; keep the archive local to evaluation and retain only the report.

## Evaluation scope

The operator has confirmed that this use is a personal, noncommercial project under the general grant in Article 3(1), that Article 3(3)'s commercial-use conditions do not apply, and has explicitly authorized this pinned evaluation on an ephemeral GitHub-hosted runner. The model and generated translations are not bundled or redistributed; reassess the basis if Kotoha is sold or used in a business.
