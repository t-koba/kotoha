# ASR route audit

## Current Kotoha state

The iOS app exposes a file-only speech-to-text route through the deployment
boolean `KotohaAudioTextEnabled`, set true in `Info.plist`; a missing or false
value still disables the native entry point. The selected file is transcribed
into final editable source text. The exact published iOS Simulator run
`53093871302` on SHA `8bef6c4ecebbe5538e6ea7a99217285c9fd70648` passed the
`audio-transcription-on-device` native test on iOS 26.2 Simulator; this is not
physical-device, broad locale, or recognition-quality evidence.

The route accepts one selected audio file up to 16 MiB and five minutes, uses
the source-language field to select an exact or uniquely matching reported
Speech locale, and requires Speech authorization. If the locale is unavailable
or the recognizer does not report on-device support, the operation fails
closed. The request sets `requiresOnDeviceRecognition = true`; there is no
network-recognition fallback, bundled model, or automatic model download.

The native request retains scoped access to the selected file only while active
and does not copy audio into Kotoha storage. A file provider may stage or
download a selection under its own policy. Native cancellation, authorization
failures, and late results must leave the draft unchanged. The route does not
record microphone input and does not provide live capture, video, timestamps,
speaker labels or layout. Full F17/F18 acceptance remains open.

## Apple Speech file route

The iOS adapter uses `SFSpeechURLRecognitionRequest` and requires a supported
on-device recognizer before submission. The duration policy is deployed through
`KotohaAudioTextMaxSeconds` (default 300); the byte limit is 16 MiB. Speech's
locale list is matched exactly or by a unique base language, never by picking
the first regional variant. Permission is requested only after the user chooses
a file. Selected audio stays native; Dart receives only final text or a stable,
path-free failure code. A matching request ID lets cancellation settle only the
active request, and native task completion is ignored after cancellation or
engine detachment.

The API design is grounded in Apple's documentation for
`SFSpeechURLRecognitionRequest` (fetch receipt
`e70accf9531c0f8ce7d31cd85e9e82471c656eb3380a611322b44124aa5b627c`),
`requiresOnDeviceRecognition` (`1f5c83750000c1846ee7520cf48740e733d57accebd5f687764308d50ddf2902`),
and `supportsOnDeviceRecognition`
(`039c8e94986119ce51bb8d808cccc78d50516230ab0bca721fb1ce71e241c897`). These
references establish API availability and the opt-in on-device contract, not
Kotoha's accuracy or a successful runtime on every device.

## Runtime binding candidate: sherpa-onnx (evidence only)

At upstream commit
[`97b519abf0695ce5a25720bdaa3373fe2d065fa3`](https://github.com/k2-fsa/sherpa-onnx/tree/97b519abf0695ce5a25720bdaa3373fe2d065fa3),
the README advertises local streaming and non-streaming speech-to-text, lists
Dart among supported programming languages, and gives a Flutter framework
matrix covering Android and iOS arm64. These are upstream declarations, not a
Kotoha build, runtime, device or platform-support result. The pinned README
bytes are bound by fetch receipt `d8de49c37c511d448eac76ae6a7b6e91213454fe72f4293db02929b600a5bbc9`
(SHA-256 `2e919aeb83b342e8bfb68b1b560afab51fab6459395302bdf3bf16044656a1dc`);
the commit identity was read from the upstream GitHub API (receipt
`0ef62ba7ea6215684f924c3505f957b4bc91320f30dca46321e4bdfd7385c57a`).

The root `LICENSE` at that revision begins with Apache License 2.0 text
(receipt `8bf839d9e28606f2a32f62c27000876847595798b6ecc86b2396078f3dd1626c`,
SHA-256 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`).
This identifies only the upstream root licence text; it does not clear the
selected Flutter binding, native library, provider, toolchain or model.

## Model candidate: Paxa PoopeyASR (evidence only, not adopted)

Paxa PoopeyASR is a 50.5M-parameter Thai/English recognizer using a frame-rate
phone/boundary stage and a deeper syllable-rate encoder. Its author-reported
paper (`arXiv:2612.05198v1`, fetch receipt
`255f57b07b8c65e540232830839fb7c6fd918e0160023035f8c61e3b3b990f4c`,
SHA-256 `89609b74efecee843cd4970d58781147fec259a08b8e58dcf66e54457a680c5d`)
reports 640 ms chunks, final syllable text 640–1,280 ms after the syllable's
audio ends, and 5.1 GFLOP/s for streaming. The benchmark reports weighted Thai
CER 13.33 for whole clips and 13.84 for streaming, but these are benchmark
results, not Kotoha quality or device measurements.

The results are uneven: VISAI OpenSpeech wins five of six Thai test groups;
Paxa's advantage is close-microphone meetings, which account for 25% of the
index, while its far-microphone CER is 45.5 versus 43.1. Five of the six Thai
test groups draw from corpora represented in Paxa's training data, and those
groups supply 82.5% of the weighted index; TVSpeech is the one group with no
training split, where Paxa ranks second. The paper reports 41,753 hours of
public and proprietary training speech, says benchmark test/development clips
and matching transcripts were removed, and notes that the authors maintain
the benchmark and include an author of VISAI OpenSpeech. It evaluates clips up
to 30 seconds, not long recordings. Ablation intervals resample test clips and
do not measure variation between training runs.

Under the paper's Whisper normalization, English WER is 18.6 on FLEURS,
10.4/19.7 on LibriSpeech clean/other, and 14.6 on VoxPopuli. On 4,298 Thai
test lines containing English words, code-switch CER is 5.9 on TVSpeech, 12.6
on FLEURS, and 20.8/51.0 on close/far meetings, each above the corresponding
all-line score. Keep these conditions separate from weighted Thai CER and
preserve Thai tone/orthographic distinctions; audit the benchmark's
spoken-form normalization against Kotoha's raw and versioned normalized metrics.
The model card limits its English evidence to read speech and parliament;
conversational English is unmeasured, and output is limited to Thai and Latin
scripts.

The model-card page (fetch receipt
`f8023add18e3433f9d2288db2adfb57f2a1aa9825841938fe524a303e2654beb`,
SHA-256 `a54a606b120f0604ce68cd46630c30ee9b7e8312f20f77b2be191ea9c5504a63`)
labels the repository CC BY-SA 4.0 and says that file/content access requires
accepting conditions and sharing Hugging Face information. It states that the
weights are CC BY-SA 4.0 and `infer.py` is Apache 2.0 with attribution in
`NOTICE`; these are publisher claims on the card, not an inspection of the
gated license, notice, or source files. The paper's CC BY 4.0 license covers
the article, not the model. Exact grant scope, selected code, and complete
dependency terms remain unverified because the gate was not accepted. No gated
files or weights were accessed. Bounded configured-feed searches (results
`6750c510024c9a4e2a3e6646d43b83ac5f0ab7e7a06a4ca09c47d61d54ad7d85` and
`3f4672249fa8d0e35ed1baed604cf91644dd7ac45b4faf12fd298b4ec778df7a`) found the
official Hugging Face tree listing `LICENSE`, `LICENSE-APACHE`, `NOTICE`, and
`infer.py` but marked the repository gated; they did not surface an accessible
first-party inference-code mirror. This is an index observation, not inspection
of file contents or proof that no mirror exists. The public usage example uses
PyTorch, NumPy, and safetensors; it additionally uses `soundfile` to read audio
and Hugging Face Hub's `snapshot_download` to fetch the gated repository, then
imports its Python `infer.py`. This reference path does not establish a
Kotoha-ready mobile runtime, and the listed packages are not a complete
transitive dependency closure. The page lists fp32/bf16/int8 weights at
202/101/57 MB, but says that
`infer.py` expands int8 weights back to fp32; the smaller file reduces download
size, not inference memory or compute. The paper's faster int8 result is from a
separate author CPU engine; its implementation and target-device behavior were
not verified. The reported 161x whole-clip CPU and 50x streaming figures are
on 8 threads of an Intel Core i9-12900K, not a mobile-device result.

This is a potentially useful Thai/English research candidate, not a general
multilingual route, runtime binding, rights clearance or adoption decision.
Access gating, model and code terms, selected dependency closure, benchmark
bias, normalization, memory, energy, latency and device behavior remain open.

## External OS service candidate: ML Kit GenAI Speech Translation (evidence only)

`com.google.mlkit:genai-speech-translation:1.0.0-alpha1` (with
`com.google.mlkit:common:18.10.0`) offers on-device speech-to-text translation
from 16 kHz mono PCM audio through `SpeechTranslation.getClient(...)`: a Kotlin
Flow of partial and final `SpeechTranslatorResponse.Text` plus error and
completed responses, with `checkStatus()` and `download()` for the model. The
model is Gemini Nano V4, downloaded and managed by the AICore system service;
the reviewed page exposes no artifact digest or version that an app could bind
to Kotoha's manifest and consent contract. Google documents the audio analysis
and translation as on-device and lists NPU-class devices (Tensor G5/G6+ on
Android 14+, selected Snapdragon and Dimensity SoCs on Android 15+), a model
download needing 4.0 GB free storage and a beta `com.google.android.tts`
build; language-pair availability is a runtime check, not a published table.

The page labels the SDK alpha, "not subject to any SLA or deprecation policy".
The ML Kit GenAI API Additional Terms (2025-05-14) require the developer to be
18+, keep the app away from under-18 audiences, allow rate limits, and bar
"Preview" or "Experimental" services from production; they prohibit using the
service to develop competing models and extracting model components. The ML Kit
Terms & Privacy (2025-05-14) say input and output are processed on-device, but
Google may contact its servers for bug fixes, updated models and accelerator
compatibility, and collects performance/utilization metrics the developer must
disclose to users.

This is not an adopted route. Opaque model identity, alpha terms and an
audience restriction, an unverified device list and unmeasured quality,
latency, memory and battery behavior keep it behind the same gate classes as
the other external OS translation candidates. It bundles no weights and does
expose partial and final text, which is relevant to F17-F20 and F27.

Primary-source receipts (fetched 2026-12-19): the Speech Translation guide
(`https://developers.google.com/ml-kit/genai/speech-translation/android`,
receipt `3ccc5e584786fcdc3ba7c016bda40b4fd65eac9bc53e15a8025427b9d1bb38ae`,
SHA-256 `2c78080fa578f0fad6be74097696f4369491970bf355554962483ce0f4f0185b`,
last updated 2026-11-05); the ML Kit GenAI API Additional Terms
(`https://developers.google.com/ml-kit/genai-terms`, receipt
`d2f9afa68c6b27ca1a949f2471b8e465e92c0c9728e8a3c761ebf343f7b1569a`, SHA-256
`75f6cacb6e2786598d9d25da2eb26b949df57036a5f7493cac255c54e8efd14f`); and the
ML Kit Terms & Privacy (`https://developers.google.com/ml-kit/terms`, receipt
`d5d35bc7fa84e1eb6bc4fa4fcc701746ca3d1875609f3a89caf6ac57413c2551`, SHA-256
`b6543472cc770c074aae2951067214140a097b1b27419f6f966d108678155b41`).

## Speaker diarization candidates (evidence only, not adopted)

A searcher screening covered §14's separate speaker capabilities
(speaker-interval estimation, enrolled-voice matching, language estimation,
source separation and seat assignment). The figures below are upstream or
author published as reported in that screening; none is a Kotoha build,
device or quality measurement.

- **sherpa-onnx** (already screened above as an Apache-2.0 runtime binding
  candidate) also exposes offline and stream-based speaker diarization with
  per-stream options, speaker identification and verification, VAD, source
  separation and speech enhancement. Its diarization documentation pairs
  pyannote segmentation-3.0 with 3D-Speaker or NeMo speaker-embedding ONNX
  models. Published asset file sizes are 6,958,444 B for segmentation,
  28,281,139 B (zh-cn), 28,281,165 B (zh/en) and 29,596,979 B (en) for CAM++
  embeddings, and 71,441,527 B for ERes2NetV2 (zh-cn); a minimal
  segmentation+CAM++ pipeline is therefore about 35 MB of files before
  quantization. File size is not peak RAM.
- **3D-Speaker** (Apache-2.0 code) publishes the same model family: CAM++ has
  7.2M parameters, and its diarization recipe is VAD + segmentation +
  embedding + clustering with optional overlap detection. The authors report
  DER 10.30% on Aishell-4, 19.73% AliMeeting, 21.76% AMI-SDM, 11.75%
  VoxConverse and 18.91%/12.78% on two Chinese meeting sets.
- **NVIDIA Sortformer v1** is a 123M-parameter FastConformer-Transformer
  diarizer producing up to 4 speakers at 80 ms frames, with card-reported DER
  14.76% on DIHARD3 and 5.85/8.46/12.59% on CALLHOME 2/3/4-speaker sets. It is
  CC-BY-NC-4.0 and a NeMo/PyTorch model, so its licence and runtime do not fit
  Kotoha's distribution and engine boundary; it is not adoptable as a route.

Open points: the embedding models and benchmarks are English/Mandarin, so
Japanese voices are unmeasured; no phone latency, memory or battery figures
exist (asset sizes are not peak RAM); overlap is only detected or handed to
source separation; model terms are per artefact (the sherpa-onnx and
3D-Speaker code is Apache-2.0, while pyannote segmentation, the embedding
weights and Sortformer carry their own terms, and the pyannote model card was
gated and unaudited); and Kotoha's §21.2 acceptance (Japanese, short
utterances, similar voices, distance and noise, language switching, overlap,
unregistered speakers) remains entirely its own measurement. Diarization
models are separately acquired weights under §7.1, and voice enrolment
follows §14's consent requirements.

## Streaming model candidate: chibi-asr (evidence only, not adopted)

A searcher screening reported chibi-asr (simulacra-inc;
[HF card](https://huggingface.co/simulacra-inc/chibi-asr),
[GitHub](https://github.com/simulacra-inc/chibi-asr)): a 27.7M-parameter
Conformer encoder with a kana CTC head and a display CTC head. It writes text
while the speaker talks, 0.64 s at a time, and re-reads the utterance with a
decoder beam when speech stops. The HF card publishes Apache-2.0 weights and
code: fp32 safetensors 110.9 MB, plus int8 30.0 MB and int4 18.0 MB GGUF files
for chibi-runtime. The Python path needs PyTorch, NumPy and safetensors; the
GGUF files use chibi-runtime's own layout and run only with that
WebAssembly/browser runtime.

Card-published Japanese results, decoded as the card states and not by Kotoha:
on asr-ja-bench v1.1 (18,318 utterances, 23.4 h, scored with jacer 1.2) CER
strict mean is 12.1% (JSUT 10.0, JVNV 9.5, TEDxJP-10K 16.8, FLEURS 9.3,
SpeechBSD 8.8), flex 9.6% and kana 6.7%. The repository's comparison table lists
moonshine-streaming-small-ja 112.9M mean CER 9.0, reazonspeech-k2-v2 159M 7.4,
whisper-large-v3 1.55B 7.0, japanese-zipformer-base-k2-rs35kh 98.2M 10.7,
moonshine-streaming-tiny-ja 27.0M 10.8, chibi-asr 27.7M 12.1 and
kodama-ja-streaming-small 140.1M 25.4; each model is decoded as its own card
shows, so cross-family ranks are indicative, not one protocol. In Chrome on an
Apple M5, one thread, the int8 file runs 29.7x faster than real time with
relaxed SIMD and 20.6x with SIMD, using 61.3 MB of WebAssembly memory.

Open points: the GitHub README says the model is in development and its weights
are not published yet while the HF card publishes them, so the two first-party
sources disagree; the HF files are the current artefact with that caveat. There
is no Flutter, Android or iOS integration and no phone latency, memory or
battery measurement - the speed figure is desktop Chrome, not a phone. The
model is Japanese-only and outputs kana plus display text. Training used
ReazonSpeech v2 under Article 30-4 of the Japanese Copyright Act (not
redistributed) and Common Voice 17 (CC0), while the weights are Apache-2.0;
code and weight terms still need their own closure. Kotoha has no build, run or
quality measurement with this model.

## Gates for future user-managed model routes

- Pin and inspect the exact runtime binding, model/inference source, build
  graph, linked artefacts, ABI coverage, transitive dependency terms and
  notices under `design/specs/dependency_policy.json`; distinguish code from
  weights and article licences.
- Select only a separately user-managed model with verified terms, language
  coverage and consent flow; do not bundle weights or accept gated access on a
  user's behalf.
- Demonstrate real offline inference, load/reload, cancellation, lifecycle,
  resource control, accessibility and failure behavior on the chosen target.
- Measure quality on rights-cleared speech with declared language, noise and
  recording conditions, fixed decoding and normalization, and raw plus
  versioned normalized metrics. Report per-speaker distributions and lower-tail
  outcomes with cohort sizes alongside pooled scores; disaggregate reliable,
  consented speaker-group labels when sample sizes support it, and mark smaller
  cohorts exploratory. A 326-speaker, one-passage preprint reports Apple Speech
  under default settings rather than an enforced offline mode (arXiv:2612.41478v1;
  HTML fetch receipt `7e774737bd262df8c1be82ed5978ad4963f751df55bb18f94151f201b0bf97f2`,
  SHA-256 `26759b83c7450529b28c972e5c1ba859758668df0d1098469dbf584db67d4161`);
  it motivates disaggregated evaluation but establishes neither Kotoha route
  quality nor on-device behavior. For tonal or diacritic-sensitive orthographies,
  keep distinction-preserving WER/CER primary and report tone-stripped scores
  only as separate diagnostics. FonBench (arXiv:
  [2612.04743v1](https://arxiv.org/html/2612.04743v1); HTML receipt
  `b43c8b25cd51da316a2bb8cd7190ac0c16a67c3129d9b1d57381721bc214552b`,
  SHA-256 `424d4629c3e034eaade57b8d1ce3a9b08818a908d29254f74b7f818c029b3971`)
  reports its tone-free-trained control at 59.70% WER with tone and 12.29% after
  tone stripping on a private Fongbe test; this illustrates metric sensitivity
  on one corpus only and is neither Kotoha quality nor clearance to use the data.
- Evaluate abstention on a source-disjoint, locked set: report lexical output
  on message-free input separately from false silence and reference-token
  deletions on valid speech, stratified by language and acoustic condition
  (including clean, low-SNR, accent or far-microphone conditions where relevant).
  Compare null-score interventions with native/external VAD, no-speech and
  endpoint gates on the same set, predeclare the cost trade-offs, and measure
  legitimate translation shortening separately if EOS bias is used in NMT.
  Borodin et al., *The Null Token Knows: Reducing Message-Free Hallucination
  in ASR and NMT* (arXiv:2608.15940v2; HTML fetch receipt
  `cf5ce2fc42bd10c01661a7c5e93a132dd4a8d84d82fb2be91c1e08b1320c4eb2`;
  SHA-256 `248b75e2094c5626a8937ffa1eb726bc4a1a5acd90a15db49d8a4f30ec6150b6`)
  reports suppression/deletion trade-offs in specific Whisper and NMT settings;
  these are author-reported results, not Kotoha measurements or proof of
  cross-model transfer.

Until these gates are met, sherpa-onnx and Paxa PoopeyASR remain research
candidates only: no plugin pin, model acquisition, engine adoption, quality
claim or platform claim follows from this audit.
