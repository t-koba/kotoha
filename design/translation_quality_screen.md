# PLaMo per-language quality screen

This is a developer-only measurement protocol, not a product capability or a user-facing quality claim. The operator selected PLaMo 3 Translate 0.8B Q4_K_M for personal use; users supply the package locally, and Kotoha does not bundle or redistribute it.

## F01 meaning screen and route policy

The −3 chrF++ lower-bound comparison against released systems helps compare variants and set expectations, but it is not F01 acceptance. F01 requires separate evidence for meaning preservation and for any explicitly requested variety, script or register, per documented direction; an aggregate cannot decide either. The self-authored finite vector is a bounded diagnostic, not a general semantic evaluator or an automatic route threshold. A pattern mismatch is not a confirmed meaning error, and even a complete vector match cannot enable a route by itself.

The app-root prompting map remains empty and ordinary Android builds omit the native runtime. Product translation stays disabled while the independent deployment, package/consent, runtime/rights, offline/privacy, accessibility and platform gates are evaluated; this developer-only screen adds no product dependency.

The latest exact input-free PLaMo run is opt-in Android run
[52269451484](https://github.com/t-koba/kotoha/actions/runs/52269451484) on published SHA
`9f7fd264e116d950f5e0c0eec1c17605a45b2e2d`. It used vector `f01-meaning-v3` and model
`plamo-3-translate-0.8b` (SHA-256
`70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6`). Its validated text-free report
artifact `android-plamo-f01-meaning-results-1/plamo-f01-results.json` is 2,701 bytes (SHA-256
`2a953126777d778fe685567831fe79f36b691d8eacd3d5de9485f77cc3220487`), matching the prior v3 report
from run [52213454004](https://github.com/t-koba/kotoha/actions/runs/52213454004).

| Direction | Meaning screen | Preserved | Omitted / unmatched | Reversed | Form |
|---|---|---:|---:|---:|---|
| English → Japanese | `not_passed` | 7/8 | 1 (proper name) | 0 | `not_requested` |
| Japanese → English | `not_passed` | 6/8 | 2 (comparison, prohibition) | 0 | `not_requested` |
| English → Gujarati | `not_assessed` (`inference_failed`) | — | — | — | `not_requested` |
| English → Malayalam | `not_assessed` (`inference_failed`) | — | — | — | `not_requested` |

The report retains fixed case IDs, categories, result codes, counts, direction status and provenance, but no source text, references, context or generated translations. `omitted_or_unmatched` means a required authored pattern did not match; it does not establish a human-verified omission or broad semantic judgment. Completed-direction categories are limited review evidence, not a quality badge or admission threshold. No requested variety, dialect, script or register was assessed; English → Kannada is outside the model's documented coverage.

The exact run ended in failure; its schema-3 failure-status artifact
`android-plamo-f01-failure-status-1/plamo-f01-failure-status.json` is 385 bytes (SHA-256
`d5db6d51b7b15167d1d2a8b0533cadfc728f032d0b5213fb71d935e491b10490`). It records
`harness_or_protocol_failed` at `poll_deadline` for English → Gujarati and English → Malayalam,
cleanup confirmed, with 4/8 segments committed for each. Both directions remain `not_assessed`;
segment counts are progress diagnostics, not quality results, and no generated text is retained. The
same run’s workspace metrics artifact `android-plamo-workspace-1/plamo-workspace-metrics.csv` is 159
bytes (SHA-256 `840d976a0c214a93b125b2348441f97c6cc11e30a3ff7b9d730ce994a5e911c7`); it records
23,445 ms for English → Japanese and 21,323 ms for Japanese → English to first nonblank output on a
hosted emulator, not device-performance evidence.

The superseded v2 report from run [52110573136](https://github.com/t-koba/kotoha/actions/runs/52110573136) on SHA `89583bf50c4fc235901e7cb9d44606c2fb4ca3e1` was 2,705 bytes (SHA-256 `260e8f2343489eb7e15da241c32651db33c5868ce88909eef1b5f220453f9ee3`). It had the same English → Japanese and Japanese → English pattern results, but no reliable Gujarati or Malayalam vectors; v3 is the current assessment. Vector v3 uses eight self-authored cases per direction for quantity/unit, date, name, negation, agent/patient roles, condition, comparison and prohibition, with independently authored positive and reversed patterns. Its comparison rules distinguish which box is larger, and its prohibition case includes the equivalent “keep the file closed while syncing” form. Each generated translation is held only in memory and classified as `preserved`, `reversed`, `omitted_or_unmatched` or `missing_output`. The screen can miss meaning changes outside its authored patterns. English → Gujarati and English → Malayalam remain `not_assessed` after inference failure, not assessed as failures; no direction's result replaces another direction's evidence or independent product gates. If independent evidence establishes material meaning loss, keep that direction unavailable with its reason. Valid reports remain seven-day artifacts; ordinary evidence CI remains at 60 minutes.

## English source (WMT24++)

[Run 52001648866](https://github.com/t-koba/kotoha/actions/runs/52001648866) on `ae3b589ade403bad5b2f0ab04d2eeb42e007b943` completed **400/400** pinned examples with no incomplete examples or runner errors. Each direction has 100 examples, 25 from each of literary, news, social, and speech; all domain canaries were nonempty. The run uses the current chunker, which requires a following separator for ASCII punctuation cuts, with the context-derived generation budget (minimum 128 output tokens, eight per prompt token, clamped to model context); 128 is a floor, not the former fixed cap. This rerun on the current published head reproduced the pooled scores, differences, and lower bounds of the earlier complete run exactly at the precision shown below. It establishes complete sample coverage and automatic metric results, not human quality, device performance, or app-route acceptance.

The table shows chrF++ points from `plamo-quality-report-52001648866-1/plamo-quality-report.json` (76,837 bytes; SHA-256 `602e70acc0919ea208ff2aa9a84fd7ace56d0985b3a808ca4f13d45b4e999fa2`) and the paired comparison from `plamo-quality-comparison-52001648866-1/comparison.json` (78,932 bytes; SHA-256 `d30f9e3b45f4ccd1bdd7dba3d41ecb0f5de475db023460a44d036843b1aab67c`). The reports contain sample IDs, statuses, reason codes, aggregate metrics, comparison, and provenance—not sample text or translations. The paired screen uses the pinned MTME release (archive SHA-256 `6708eec9aaa8a9deca5e370bdd0e23db4881aeca129f29d5281575eaa66c7e10`), 10,000 stratified resamples with seed 42, and the unchanged −3-point margin. Difference is PLaMo minus the best released system; the lower bound is one-sided 95%. All four bounds remain below −3, so none meets that comparative screen.

| From English to | Literary | News | Social | Speech | Pooled | Best released | Difference | Lower bound |
|---|---:|---:|---:|---:|---:|---|---:|---:|
| Japanese | 26.30 | 35.16 | 31.53 | 26.80 | 30.22 | DeepL 34.78 | −4.56 | −9.42 |
| Gujarati | 43.70 | 47.18 | 48.44 | 51.95 | 48.30 | Google 52.38 | −4.08 | −5.22 |
| Kannada | 1.12 | 1.23 | 7.25 | 0.96 | 1.65 | Google 58.13 | −56.48 | −58.80 |
| Malayalam | 46.25 | 45.78 | 44.31 | 46.39 | 46.00 | Microsoft 52.47 | −6.47 | −7.81 |

**Kannada is outside the model’s documented coverage.** The [pinned GGUF model card](https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF/blob/437115d67f543bcf630eac1cdc0735f8cdee4b2e/README.md#supported-languages) documents 53 supported languages; its language list includes `en`, `ja`, `gu` and `ml`, but omits `kn`. The fixed baseline still measures all 100 `en-kn_IN` samples, mapping the target to `lang=kn`; this is an out-of-coverage result, not a product direction. The text-free statistics cannot identify the generated language.

Compare systems within a direction, not raw scores across scripts or datasets.

## English-source document-context experiment

[Run 52072502561](https://github.com/t-koba/kotoha/actions/runs/52072502561) on `8cebb775adaffdc08857bb1237efec2ae8714b6e` completed the three supported English-source directions, 100 selected examples each, with nonempty canaries and no incomplete examples or runner errors. It used the same pinned IDs, PLaMo model, scorer, released-system outputs, and bootstrap gate as the no-context baseline. The `previous` strategy passed only the immediate prior same-document source segment's final product chunk as source-only PFML3 context when an eligible predecessor existed; Kannada remained excluded.

The paired comparison uses 10,000 stratified resamples, seed 42, and the unchanged −3-point lower-bound gate. Difference is PLaMo minus the best released system. The table compares it with the matched no-context baseline above; report and comparison artifacts contain only IDs, status/reason codes, metrics, and provenance, not source text, context, or generated translations. Report: 58,468 bytes, SHA-256 `d127ea881b87007d8607237e0c25ce314c4a070e9821ebca2e4f7c958d99e1f0`; comparison: 60,128 bytes, SHA-256 `82c3cbb163b28a45318fc861818a631e0efc3de87d8f81aab3e573882869bc4f`.

| From English to | No-context difference | Context difference | Context lower bound | −3 screen |
|---|---:|---:|---:|---|
| Japanese | −4.56 | −4.64 | −9.50 | Below −3 |
| Gujarati | −4.08 | −3.20 | −4.37 | Below −3 |
| Malayalam | −6.47 | −5.53 | −6.94 | Below −3 |

Gujarati and Malayalam point differences improved, while Japanese was slightly lower; none of the three context lower bounds reaches −3. Context therefore does not establish F01 acceptance either. Every product translation route remains disabled for the separate gates above. This host experiment establishes neither human quality nor device performance or app-route acceptance.

## Japanese → English: independent WMT23 screen

[Run 51914443240](https://github.com/t-koba/kotoha/actions/runs/51914443240) at `bdf9d4de9b95a3e8ca4ec6adae8323f821f59ec3` completed **100/100** examples (101 chunks, no retry splits or runner errors). In `plamo-quality-ja-en-51914443240-1/ja-en.json`, PLaMo scored **49.24** pooled versus **51.80** for GPT4-5shot, the best of 17 submissions. The difference was **−2.56**, with a one-sided 95% lower bound of **−4.25**. Domain scores were 48.75 (ad), 48.93 (ec), 46.26 (news), 52.05 (qa) and 50.82 (user_review). These are host results, not Android or human assessments.

Manual `plamo-quality.yml` dispatch defaults to `all`, the full 400-example WMT24++ baseline across the four English-source directions. Choose `ja-en` for the independent WMT23 sample or a single WMT24++ direction only when deliberately measuring a subset; keep domain and range inputs at their defaults for a complete baseline. Push checks never run inference. The separate manual `plamo-context-quality.yml` is an opt-in experiment over only `en→ja_JP`, `en→gu_IN`, and `en→ml_IN`; it keeps the same sample IDs, model, scorer, released-system comparator, and −3 comparative screen. Its provenance is distinct from the baseline, and aggregation rejects mixed context strategies. Kannada is not included because it is outside the pinned model card's documented language coverage.

Use the [official WMT23 general translation submissions](https://github.com/wmt-conference/wmt23-news-systems/tree/460aa1ca168816b6438e38d3c4ee6026099a4db4) (`xml/wmttest2023.ja-en.all.xml`, SHA-256 `ed25056af609891111a7ee2e60d4b1c7a5309f7bff06bf5f5b16e2d89d040e56`) only as a temporary evaluation input. No redistribution license is assumed. Keep IDs as zero-based selection ordinals, sufficient statistics, failure codes, comparison and provenance, not model bytes, corpus text or translations.

For each of `ad`, `ec`, `news`, `qa`, `user_review` in that order, take the 20 documents with lowest SHA-256 of UTF-8 document ID. Within each take the segment with lowest SHA-256 of UTF-8 `document ID<TAB>segment ID`. The ordered keys joined by LF without final LF hash to `15b50d0e21e658e0e8e91eaa2d61546b19ea86cd64b1db6d383945063d6f6606`. This gives equal sample counts by domain without repeated documents.

Use Japanese source, English target and the same runtime, recovery and chrF++ settings below. Require all 100 results and no runner errors before scoring against `refA`; this release has no WMT24++ canary. Compare against all 17 submitted machine outputs on exactly these segments. Apply the same paired gate (10,000 replicates, seed 42, **20** draws per domain in selection order, reselect best system each draw, one-sided 95% lower bound ≥ −3). Do not compare absolute scores with WMT24++, infer unseen training data, or equate a comparative result against this older field with human acceptance or product availability.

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

Draw 10,000 paired bootstrap replicates per direction (Python 3.12 `Random(42)`, 25 draws with replacement within each domain, in domain then numeric ID order). Pool chrF++ statistics and reselect the highest scoring released system on each draw of 100. For this comparative screen, report the one-sided 95% percentile lower bound (500th smallest difference, PLaMo minus best released) per direction against the −3-point reference. Workflow success means the comparison ran; it is not an F01 acceptance decision. This segment-level screen does not account for within-document dependence, establish training-set independence or measure human preference.

If aggregation or comparison fails, rerun the aggregate job while the original shard artifacts are retained (30 days). It reads all attempts of the current run and discovers other manual baseline runs at the exact same commit. Reports from a different commit cannot fill gaps.

To reproduce without inference, install `tools/engine_probe/requirements-quality.txt` and run `python tools/engine_probe/mtme_compare.py mt-metrics-eval-v2.tgz SHARD_DIRECTORY SOURCE_SHA comparison.json` on the raw text-free shard artifacts from one revision. The script fetches the pinned references; keep the archive local to evaluation and retain only the report.

## Evaluation scope

The operator has confirmed that this use is a personal, noncommercial project under the general grant in Article 3(1), that Article 3(3)'s commercial-use conditions do not apply, and has explicitly authorized this pinned evaluation on an ephemeral GitHub-hosted runner. The model and generated translations are not bundled or redistributed; reassess the basis if Kotoha is sold or used in a business.
