# Document OCR route audit

## Current Kotoha state

Kotoha has no adopted OCR or document-parsing route. The text workspace reads
UTF-8 text and Markdown through the text importer, and the structured JSON
panel edits string values of already-valid JSON. Image, camera, screen and PDF
extraction (F06, F07, F09, F10) are defined in the design and acceptance
matrix but are not delivered, and no OCR engine, model or runtime is a
dependency.

## Model candidate: Stockmark-OCR (evidence only, not adopted)

A searcher screening reported [Stockmark-OCR](https://huggingface.co/stockmark/Stockmark-OCR)
(Stockmark; arXiv:2612.12515): a 0.8B-parameter end-to-end OCR/document-parsing
VLM for Japanese, initialized from Qwen3.5-0.8B-Base and released under
Apache-2.0. Given one page image it outputs every block as JSON: class,
bounding box, transcribed content and reading order. It targets mixed
vertical/horizontal writing, non-local reading order in multi-column (段組) and
two-page-spread (見開き) layouts, tate-chū-yoko, warichū, furigana and
handwriting. Training was supervised fine-tuning on about 600K synthetic
rendered pages, verifiable preference optimization on born-digital PDF pages
scored against the PDF text layer, and online DAPO with a composite verifiable
reward.

Author-run figures, greedy under one protocol with 16 compared models, as
summarized in that screening; none is a Kotoha measurement:

- OmniDocBench-JASyn, 518 synthetic Japanese pages over 14 layouts: overall
  93.58, text ED 0.0579, table TEDS 93.89, formula CDM 92.63, reading-order ED
  0.1925. The same table reports Qwen3.8-Flash-Next (125B-A6B) 91.64,
  MistralOCR-4.1 (API) 93.07, MinerU2.5-Pro-2605 (1.2B) 92.08, PaddleOCR-VL-1.6
  (0.9B) 81.38, sarashina2.2-ocr (3B) 80.96 and YomiToku 0.16.2 50.57.
- VJRODa, 89 real vertically written pages (public notices, council reports):
  CER 0.0628, BLEU 96.27. YomiToku reports CER 0.0715 and BLEU 97.15 there.
- JaWildText handwriting_ocr, 1,065 photos: all 0.8849 (horizontal 0.8901,
  vertical 0.8710), below general VLMs such as Qwen3.8-Flash-Next 0.9654 and
  Qwen3.8-27B 0.9513, and below YomiToku 0.9069. The card attributes this to
  synthetic-only handwriting training data.

Conditions: bf16 weights are about 3.4 GB. The published quickstart serves it
with vLLM (vllm/vllm-openai:v0.26.0), recommends 16 GB or more GPU memory for
the KV cache, uses max_model_len 16384 (about 3,500 image tokens plus 8,192
output tokens), input images of 2.5-3.6 MP with sides as multiples of 32 sent
as PNG, the fixed prompt `STMK OCR`, temperature 0 and no thinking.

Open points: every figure is publisher-run and the Japanese benchmark is
synthetic; handwriting is weak; there is no phone or CPU latency, memory or
quantized-weight measurement, and the documented runtime is a GPU vLLM server,
not an on-device engine; no independent reproduction exists. Base-model
provenance and any Qwen terms beyond the Apache-2.0 declaration need checking
before acquisition. The bf16 artefact is far above a phone-friendly working
set without quantization, which is unmeasured.

## Platform OCR candidates (evidence only, not adopted)

Platform APIs may avoid Kotoha-managed OCR weights while still executing
OS-provided recognition models; their coverage is platform-specific and they
are not yet Kotoha routes:

- [Apple Vision text recognition](https://developer.apple.com/documentation/vision/recognizing-text-in-images) states that Vision runs on the user's device and supports offline use. Its fast recognition path uses a small machine-learning model; its accurate path uses a neural network. `VNRecognizeTextRequest` can report language identifiers supported by the request's recognition level and revision, so this is not a fixed Kotoha language-coverage list. Vision would avoid Kotoha bundling or downloading OCR weights, but it is not model-free: it relies on Apple-managed recognition models. Whether that system-provided inference fits the operator's sole-model decision remains unresolved; no Vision route is adopted.
- [Android ML Kit Text Recognition v2](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) offers bundled, statically linked recognizers for Latin, Chinese, Devanagari, Japanese and Korean scripts. Google reports about 4 MB added per script and architecture for the bundled option, with non-Latin recognizers slower than Latin on most devices. This script list does not establish Kotoha language coverage, and using the bundled option would add model assets and a dependency whose terms and distribution conditions still need review.

These vendor descriptions establish neither Kotoha quality, offline behavior in its app lifecycle, reading order or layout fidelity, nor support for the F06/F07/F10 workflows. Before any adoption, resolve the model-policy boundary, map exact OS/API availability and language/script coverage to the workspace contract, close dependency and privacy requirements, and measure recognition, memory and latency on supported devices. No route is enabled by this screening.

## Adoption gates

- Establish an on-device runtime and quantization path with measured peak
  memory, latency and thermal behaviour on target hardware; a GPU vLLM server
  is not a route.
- Pin the exact weights and source, verify their hashes, and close the licence
  and notice inventory for the artefact, including base-model provenance.
- Prove reading order, block classification and text fidelity on
  rights-cleared Japanese pages with declared layouts (vertical/horizontal,
  multi-column, spread, furigana, handwriting) against a fixed normalization.
- Define how OCR text enters the workspace's existing source/translation
  editing contract and how regions map back to the page without rewriting
  user text.

Until these gates are met, Stockmark-OCR remains a research candidate only:
no model acquisition, engine adoption, quality or platform claim follows from
this audit.
