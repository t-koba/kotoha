# Document OCR route audit

## Current Kotoha state

Kotoha provides user-triggered still-image-to-editable-text routes on iOS and
macOS through Apple Vision, and on Windows through the Windows-provided
`Windows.Media.Ocr` API. The PDF reading-order review on iOS and macOS can
separately recognize one selected image-only page at a time. No image
translation, camera/live/screen capture, crop editor or PDF reconstruction is
provided; Android and web keep image-only PDF pages marked as needing OCR.

Apple's `KotohaImageTextRecognitionLevel` in each app `Info.plist` selects
`accurate` on iOS and `fast` on macOS because the accurate request failed on the
measured macOS host. Apple Vision's top candidate for each observation becomes
plain text in the source editor. The PDF route returns regions for review and
reorder, renders only the selected page with Core Graphics' rotation-aware
transform, and maps Vision's normalized lower-left boxes back to PDF page-space
bounds. It does not change or reconstruct the PDF. The current source-language
code must match an API-reported Apple Vision language exactly or map by base
code to one unique language; no unreported language is guessed. ImageIO
orientation metadata is validated and passed to Vision's
[orientation-aware data initializer](https://developer.apple.com/documentation/vision/vnimagerequesthandler/init%28data%3Aorientation%3Aoptions%3A)).
Absent image metadata is upright; malformed values fail closed.

On Windows, **Recognize text in image** uses `FileSelectorPlatform.openFile` in
Dart, reads bounded bytes in memory, and sends them through the
`org.kotoha/text_import` `recognizeImageBytes` handler. The runner decodes the
image in memory, applies EXIF orientation, enforces the deployment's
`KOTOHA_IMAGE_TEXT_MAX_PIXELS` CMake-cache policy (default 16 million; invalid
values fail configuration), and scales the decoded image to the OCR engine's
reported `MaxImageDimension`. It passes the current source language only after
an exact or unique base-language match against
`OcrEngine.AvailableRecognizerLanguages`. It never installs or downloads an OCR
language pack, bundles recognition weights, or retains the selected image path.
Only OS-installed OCR languages are available; their presence is not evidence
of natural-image accuracy or broad multilingual coverage. Android and web have
no still-image OCR route, and image-only PDF pages on those platforms and
Windows remain marked as needing OCR.

All routes use the existing source-replacement confirmation when text is
already present; translated text remains in place and may be marked for review
when the source changes. A source-text or source-language change during
recognition discards stale output. Picker cancellation, unsupported language,
no text, oversize input, or recognition failure leaves the draft unchanged.
The selected image bytes stay in bounded memory for the active import and the
recognized text becomes the normal editable source. The shared compressed-byte
limit is 8 MiB. Apple images and rendered PDF pages use the deployment's
`KotohaImageTextMaxPixels` `Info.plist` policy, defaulting to 16 million pixels;
PDF pages render at up to 2 pixels per PDF point and scale down to that budget.
Kotoha does not write selected image bytes or recognized text to a separate
file or send them through an app network route, though a system file provider
may stage or download a selected file. These routes do not claim general OCR
quality, reading order, layout fidelity, multilingual coverage, or
physical-device behavior.

The Windows implementation links against the system WinRT API through the
Windows SDK (`windowsapp` and `ole32`); Kotoha does not redistribute OCR runtime
binaries or language-pack assets. This is a platform-runtime integration, not a
third-party OCR dependency. Its native synthetic test is included in Windows
CI; exact Windows execution remains pending, and even a pass would be API
coverage only, not real-image or physical-device evidence.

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
  This OS-managed capability is evaluated without adding recognition weights
  or third-party runtime code to Kotoha's distribution.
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
  `Foundation._GenericObjCError` code 0. The current macOS still-image route
  therefore uses the `.fast` profile and gates on its runtime-reported
  language list; the probe did not report Japanese for that profile. This
  enables only a narrow user-selected image-to-plain-text path, not PDF OCR or
  a general multilingual quality claim. Its accurate language enumeration was
  `[en-US]`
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
  The iOS still-image route described above is now implemented with the
  accurate/current-revision request. This synthetic probe remains diagnostic
  only: it does not establish real-image quality, supported product languages,
  physical-device behavior, privacy lifecycle or performance. It does not
  justify Android OCR or any broader image/document workflow.
- [Windows.Media.Ocr](https://learn.microsoft.com/uwp/api/windows.media.ocr.ocrengine)
  is an OS-provided WinRT recognition API. Kotoha calls it only with a language
  already returned by `OcrEngine.AvailableRecognizerLanguages`; it does not
  install or download OCR language packs or bundle weights. Installed language
  packs and their recognition quality depend on the Windows installation and
  available updates, and an installed pack is not evidence of accuracy for
  natural images or a general multilingual claim. The native Windows synthetic
  test is in the Windows CI job and its exact Windows execution is still
  pending. If passed, it will be an API check for one synthetic fixture and
  failure outcomes with the runner's installed pack, not natural-image,
  physical-device or multilingual evidence. This platform API adds no
  third-party OCR code or recognition weights to Kotoha's distribution.
- [Android ML Kit Text Recognition v2](https://developers.google.com/ml-kit/vision/text-recognition/v2/android)
  has bundled recognizers for Latin, Chinese, Devanagari, Japanese and Korean
  scripts. Google reports about 4 MB added per script and architecture, with
  non-Latin recognizers slower than Latin on most devices. Bundled weights ship
  in the application and are excluded by the current distribution boundary.
  The script list does not establish Kotoha language coverage.

  Google also documents an unbundled variant, delivered through Google Play
  Services, whose recognizer model is downloaded dynamically. If the model is
  neither installed at app-install time nor explicitly requested, the first
  recognizer invocation triggers its download; requests made before it is
  ready return no result. The [Google Play services
  `ModuleInstallClient`](https://developers.google.com/android/reference/com/google/android/gms/common/moduleinstall/ModuleInstallClient)
  exposes `areModulesAvailable` as a check without installing and
  `installModules` as the request to initiate installation. This could support
  a user-initiated install only if
  Kotoha gates every recognition call on module availability and never invokes
  the recognizer to cause its implicit first-use download. That gate is not
  implemented or tested, and the unbundled dependency still requires Google
  Play Services; the standard Android CI AVD selects the `default` image, not a
  `google_apis` image. The separate model download size, supported-device
  behavior and complete rights/notices remain unverified. Google's [ML Kit
  Terms and Privacy](https://developers.google.com/ml-kit/terms) say input and
  output processing is on-device and that this content is not sent to Google,
  but the APIs may contact Google for fixes, updated models and accelerator
  compatibility, and send performance/usage metrics; the terms incorporate
  Google's APIs Terms of Service. These statements are not a Kotoha privacy or
  offline assessment. Telemetry disclosure, offline behavior after install,
  real-image quality, memory and latency also remain unverified. This is an
  integration candidate, not an adopted Android route; no OS-provided Android
  OCR route has been established.

Vendor descriptions establish neither Kotoha quality nor the F06/F07/F10
workflows. Vision's on-device/offline statement does not prove the app's full
file lifecycle, privacy behavior, language coverage on supported OS versions,
reading order, layout fidelity or performance. Only the narrow iOS, macOS and Windows
still-image routes and the selected iOS/macOS image-only PDF-page routes are
enabled; the Android unbundled candidate is not adopted, and broader OCR and
image translation remain out of scope.

## Adoption gates

The standalone acceptance is a user-selected still image or one image-only
page in an imported PDF yielding editable plain text in the existing source
workspace without requiring translation. iOS connects image selection and PDF
page review with the accurate request; macOS connects one selected image and
one selected PDF page with the fast request. Windows connects one selected
still image with `Windows.Media.Ocr` and only OCR language packs already
installed on the OS. All routes use runtime language reporting, bounded
in-memory input, typed errors and the existing replacement confirmation. Source
text or language changes during recognition prevent stale text from being
applied. PDF page regions can be reordered, but there is no crop editor, quality
claim or translated-PDF reconstruction. The routes do not complete F06 image
translation, F07 camera translation or a full F10 image-PDF translation
workflow.

Remaining product evidence is deliberately narrow: rights-cleared or
self-authored real-image samples across any additional scripts/layouts Kotoha
might claim, reading-order and text-error review, plus latency and peak-memory
measurements on the actual devices and OS versions Kotoha might support. The
synthetic Vision probes and native fixtures, including the Windows synthetic
fixture, establish only a small API check; exact published iOS, macOS and
Windows CI must pass before this delivery is complete, and none establishes
natural-image quality, general multilingual coverage or physical-device
behavior. The configured raster ceiling bounds input area but does not measure
Vision's or Windows OCR's peak memory. File bytes are held in memory by
Kotoha's adapter, but a system provider's staging/download behavior is outside
that adapter's control. Windows language availability is limited to OCR packs
already installed on the OS. Until further evidence changes scope, keep claims
at the OS-provided, user-selected, single-image/plain-text boundary, plus one
PDF page at a time on iOS and macOS, and expose unsupported languages honestly.

For a separately installed OCR model such as Stockmark-OCR, additionally close
the exact source/weight provenance and licence/notice inventory, establish a
phone-capable on-device runtime and quantization path, and measure memory,
latency and thermal behavior on the target hardware. The published GPU vLLM
configuration is not an on-device route. Stockmark-OCR remains a research
candidate: no weights are acquired, no engine is adopted, and no quality or
platform claim follows from its publisher-run results.
