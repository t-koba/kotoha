# Document OCR route audit

## Current Kotoha state

Kotoha has no Kotoha-owned OCR or document-parsing route. The text workspace
reads UTF-8 text and Markdown through the text importer, and the structured
JSON panel edits string values of already-valid JSON. On supported iOS devices,
the system keyboard may offer Live Text camera input and insert recognized text
as ordinary user input (see the [user guide](../README.md)); this does not give
Kotoha an OCR API, image-region mapping, a reported language capability, or a
correction workflow. Image, camera, screen and image-PDF extraction (F06, F07,
F09, F10) are not delivered, and no OCR engine, model or runtime is a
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

## Platform OCR candidates and policy boundary

Kotoha may evaluate OS-provided recognition separately from separately installed
models. The sole approved model is a translation decision; it does not forbid an
OS-managed recognizer. Kotoha still does not bundle, redistribute, or
automatically acquire recognition weights. This permits evaluation of a system
API, not adoption or a quality/platform claim.

- [Apple Vision text recognition](https://developer.apple.com/documentation/vision/recognizing-text-in-images)
  states that processing happens on the user's device and supports offline use.
  Its fast path uses a small machine-learning model; its accurate path uses a
  neural network. `VNRecognizeTextRequest` and `VNRecognizedTextObservation` are
  available from iOS 13 and macOS 10.15; this app currently targets iOS 15 and
  macOS 12. Language support depends on recognition level and request revision.
  `recognitionLanguages` accepts ISO language codes in priority order, and the
  request can report its supported language identifiers. The current
  `supportedRecognitionLanguages()` API is available from iOS 15/macOS 12, so
  it matches the present deployment targets. Results carry recognized text and
  image locations; the API documentation does not establish Kotoha accuracy,
  general reading order, layout fidelity, device performance, or memory use.
  The operator's policy makes this OS-managed capability eligible for
  evaluation because Kotoha adds no model weights.
  A non-gating macOS Vision probe ran in CI run `52619465998` on SHA
  `107b20f0d4e2eb7b1e31c6f0f622845f29f7b1b4` (`vcs-read/48b5760072b442d48a019927a66bf6ee`).
  On macOS 27.0.1, Vision reported current/default revision 3 and supported
  revisions 1–3; the probe tested all three. For every revision, `.fast`
  returned both synthetic lines `Kotoha OCR 123` and `Layout sample 456` in
  the expected order with valid normalized lower-left boxes. The `.fast`
  language lists were `[en-US]` at
  revision 1 and `[de-DE, en-US, es-ES, fr-FR, it-IT, pt-BR]` at revisions 2
  and 3.

  `.accurate` failed on all three macOS revisions with
  `Foundation._GenericObjCError` code 0. Its language enumeration was `[en-US]`
  at revision 1; `[de-DE, en-US, es-ES, fr-FR, it-IT, pt-BR, zh-Hans, zh-Hant]`
  at revision 2; and `[ar-SA, ars-SA, cs-CZ, da-DK, de-DE, en-US, es-ES, fi-FI,
  fr-FR, hi-IN, id-ID, it-IT, ja-JP, ko-KR, mr-IN, ms-MY, nb-NO, nl-NL, nn-NO,
  no-NO, pl-PL, pt-BR, ro-RO, ru-RU, sv-SE, th-TH, tr-TR, uk-UA, vi-VT,
  yue-Hans, yue-Hant, zh-Hans, zh-Hant]` at revision 3. These are API-reported
  language enumerations, not successful recognition results; the accurate
  request failed even where a language was listed. A later macOS accessibility
  run, CI `52675669259`, recorded `nativeLabelPresent=false` and
  `announcementPresent=unavailable` for the separate source-editor probe
  (`vcs-read/f293a86dd6d84a11a085f0f8aebd5acb`); this is neither a positive nor
  a negative VoiceOver announcement result. The expected failure keeps that
  known naming limitation visible without claiming VoiceOver support.

  The latest exact non-gating probe ran as an iOS Simulator XCTest in CI run
  `52724200427` on SHA `299d4beafbd6716b7f1b8d5305e0b0f3c32a9ff5`
  (`vcs-read/5579bac6f7a744b1825234ae986c9380`,
  `vcs-read/d0a4c3c7fbd248f18726749f6639bf7a`; XCTest success:
  `vcs-read/5138be8fad9f4d199f114877df7d5077`). On iOS Simulator 26.2,
  Vision reported current/default revision 3 and supported/tested revisions
  1–3. The one self-authored two-line fixture per script is rendered text, not
  a photograph or a layout/rotation stress test.

  All six English `.fast`/`.accurate` revision combinations returned both
  expected lines in order with valid normalized lower-left boxes. For Japanese,
  revisions 1 and 2 reported `ja-JP` unavailable at both levels. Revision 3
  `.accurate` listed `ja-JP` and returned `こんにちは123` plus the exact second
  line `日本語テスト 456`; the expected first line was `こんにちは 123`, so the
  full-line comparison correctly reports a mismatch although boxes are valid.
  Revision 3 `.fast` did not list `ja-JP`. For Arabic, revisions 1 and 2
  reported `ar-SA` unavailable at both levels; revision 3 `.accurate` listed
  `ar-SA` and returned both expected lines in order with valid boxes, while
  revision 3 `.fast` did not list `ar-SA`. These API-reported identifiers and
  outcomes are limited to this Simulator OS and these generated fixtures. They
  do not establish real-image quality, physical-device behavior, privacy or
  file lifecycle, performance, or a usable multilingual product route. The
  older iOS English-only result above is superseded for this fixture matrix;
  the historical macOS probe remains a separate English-only observation.
  Vision remains unadopted; all product adoption gates below still apply.
- [Android ML Kit Text Recognition v2](https://developers.google.com/ml-kit/vision/text-recognition/v2/android)
  offers bundled, statically linked recognizers for Latin, Chinese, Devanagari,
  Japanese and Korean scripts. Google reports about 4 MB added per script and
  architecture, with non-Latin recognizers slower than Latin on most devices.
  This bundled option ships recognizer weights in the application and is
  excluded by the current distribution boundary. The script list does not
  establish Kotoha language coverage. No unbundled or OS-managed Android route
  has been assessed or adopted.

Vendor descriptions establish neither Kotoha quality nor the F06/F07/F10
workflows. Vision's on-device/offline statement does not prove the app's full
file lifecycle, privacy behavior, language coverage on supported OS versions,
reading order, layout fidelity, or performance. No OCR route is enabled.

## Adoption gates

For a platform API, first establish the exact OS/API and runtime language
capability matrix; show unsupported combinations honestly. Verify that selected
image bytes are processed on-device, are not written or sent elsewhere, and
are released on cancellation or failure. Measure recognition error by script,
orientation and layout on self-authored or rights-cleared images; test text
ordering, bounding-box correspondence and user correction separately. Measure
latency, peak memory and sustained load on each claimed platform. Connect
results only to an editable in-memory source workflow with accessible selection,
progress, cancellation, error and correction states. The standalone acceptance
under evaluation is recognition-only: a user-selected still image yields text
in the existing editable source workspace without requiring translation. This
slice is independently gated and would not complete F06 image translation, F07
camera translation, or F10 image-PDF reading.

For a separately installed OCR model such as Stockmark-OCR, additionally close
the exact source/weight provenance and licence/notice inventory, establish a
phone-capable on-device runtime and quantization path, and measure memory,
latency and thermal behavior on the target hardware. The published GPU vLLM
configuration is not an on-device route. Stockmark-OCR remains a research
candidate: no weights are acquired, no engine is adopted, and no quality or
platform claim follows from its publisher-run results.
