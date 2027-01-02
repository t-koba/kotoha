# Speech recognition route

## Current route

Kotoha exposes selected-file speech transcription on iOS and macOS through
Apple's Speech framework. Both routes require a runtime-reported source locale,
Speech authorization, `isAvailable`, and `supportsOnDeviceRecognition`; they
set `requiresOnDeviceRecognition = true` and disable partial results. The user
chooses either a plain-text transcript or an editable WebVTT source built from
final segment text ranges and timestamps. There is no network fallback, bundled
speech model or automatic model download. The common byte limit is 16 MiB and
the duration ceiling is 300 seconds.

On iOS, the picker accepts audio and standard movie/video UTTypes. The user
selects one file; Kotoha does not record microphone or live audio. Audio-only
files use the direct file path. For a movie, the native adapter takes a bounded
streaming snapshot of the selected file while holding its security-scoped
coordinated read access, then leaves that scope before asynchronous extraction.
The local snapshot is inspected with AVFoundation: a movie without an audio
track or with multiple audio tracks fails closed instead of selecting an
alternate language track. Its single audio track is exported to a temporary M4A
in an app-private unique temporary directory; that directory is removed on
success, failure, cancellation and engine detach. Before exposing the audio
route at app startup, Kotoha removes abandoned UUID staging directories left by
an earlier process. Cleanup only enumerates the app's exact staging prefix and
UUID directory names; the scan runs once before the process accepts audio
work, so it never rescans a live request. A cleanup error disables this route
without affecting text imports or exposing a path.

On macOS, the desktop file selector accepts AIFF, CAF, M4A, MP3 and WAV audio
files only. Kotoha streams the selected file through the 16 MiB bound, sends
only its bytes and extension to the native adapter, and stages them in an
app-private unique temporary directory for AVFoundation duration inspection
and `SFSpeechURLRecognitionRequest`. The temporary copy is removed on success,
failure, cancellation and engine detach; abandoned UUID staging directories
are removed before the first route is exposed in a new process. Cleanup errors
fail closed for speech only. The selected path is not sent to the recognizer or
retained by Kotoha. No microphone or video route is exposed.

A source language must match a reported Speech locale exactly or have exactly
one matching base language; ambiguous and unsupported locales fail closed.
Speech authorization is requested only after file selection, and the adapter
checks on-device support before and after authorization. macOS uses the
configured `KotohaAudioTextEnabled` gate and `KotohaAudioTextMaxSeconds` policy;
a missing or invalid policy fails closed. A matching request ID cancels only
the active operation, removes temporary files and ignores late results.
Cancellation and recognition failures do not apply text to the workspace.

Timed requests enable Apple's `addsPunctuation` property on iOS 16+ and
macOS 13+; plain-text transcription leaves it off. The converter groups final
segments at recognized Unicode sentence-terminal punctuation. If punctuation
is absent or a sentence is longer, it closes before a segment would take the
cue past five seconds. If a single segment itself exceeds five seconds, it
fails closed rather than inventing timing within the segment. Missing, invalid
or out-of-range segment timing and documents beyond
the subtitle editor's source/cue limits fail without changing the draft; the
recognizer's ranges and timestamps are not a claim about transcription quality.
Neither platform route provides live captions, speaker labels or playback
synchronization. macOS does not import video. Full F17/F18 acceptance remains
open; the related media requirements are in the
[acceptance matrix](appendices/acceptance_matrix.md).

The Apple API documents `SFSpeechURLRecognitionRequest` for recorded-file
recognition on macOS 10.15+, and both `supportsOnDeviceRecognition` and
`requiresOnDeviceRecognition` on macOS 10.15+. Kotoha's macOS deployment target
is 12.0. See Apple's [`SFSpeechURLRecognitionRequest`](https://developer.apple.com/documentation/speech/sfspeechurlrecognitionrequest),
[`requiresOnDeviceRecognition`](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)
and [`supportsOnDeviceRecognition`](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition) references. Apple defines an [`SFTranscriptionSegment`](https://developer.apple.com/documentation/speech/sftranscriptionsegment) as a discrete utterance that may contain a word or a group of words; its UTF-16 range, start and duration provide the source text and timing for editable cues. The converter does not estimate timing inside a segment. Apple's [`addsPunctuation`](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/addspunctuation) is available on iOS 16+ and macOS 13+ and inserts sentence punctuation when enabled; older supported OS versions use the segment-boundary duration fallback above.

## Android platform API assessment

Android's `SpeechRecognizer` is not a safe implementation of Kotoha's
user-selected-file route under the current fail-closed contract. The general
recognizer API requires `RECORD_AUDIO` and its implementation may stream audio
to remote servers. Android also exposes `createOnDeviceSpeechRecognizer` (API
31) and an on-device availability check, but service availability is not a
proof that a selected file is supported or that a particular language is
installed.

`RecognizerIntent.EXTRA_AUDIO_SOURCE` (API 33) accepts an already-opened
`ParcelFileDescriptor`; the caller supplies audio channel count, encoding and
sample rate and remains responsible for closing the descriptor. The documented
fallback is unsafe for Kotoha: if this extra is absent or the recognizer does
not support it, the recognizer opens the microphone. The platform contract
provides no capability query establishing support for this file-input extra,
so an app cannot prove that a descriptor will be consumed instead of opening
the mic. Removing `RECORD_AUDIO` is not a sound guard because the recognizer
API itself requires that permission.

`checkRecognitionSupport` and `RecognitionSupport` can report installed,
pending, supported-on-device and online language sets for a recognition
request. They do not report file-descriptor input support. Thus language
availability can be checked but does not close the input-source gap. Kotoha
has no Android speech route; adding one on this API would be a no-go unless an
implementation can establish file-only input and the required on-device
behavior without relying on undocumented service behavior. This conclusion
makes no recognition-quality or device-coverage claim.

References: [SpeechRecognizer](https://developer.android.com/reference/android/speech/SpeechRecognizer),
[RecognizerIntent](https://developer.android.com/reference/android/speech/RecognizerIntent),
and [RecognitionSupport](https://developer.android.com/reference/android/speech/RecognitionSupport).

## Optional local ASR candidate

The pinned `whisper.cpp` v1.9.5 source commit is
`d1be6fde11ac6e0407606b4e42fe72d34add8037`. Its root license is MIT, and its
README lists Android and a C-style API. The pinned OpenAI Whisper README
explicitly says its code and model weights are released under MIT; its
corresponding license is MIT. The `whisper.cpp` model README describes its GGML
files as conversions of OpenAI weights but does not state per-file terms. The
Hugging Face `openai/whisper-tiny` card separately labels that repository
`apache-2.0`; this is not a substitute for verifying the exact converted asset.
Any future import must bind exact weight bytes, origin and applicable
notices/terms, and the complete native dependency closure still needs review.

The upstream `whisper.cpp` table estimates `tiny` at 75 MiB on disk and about
273 MB memory, and `base` at 142 MiB and about 388 MB. These are upstream
estimates, not Kotoha measurements. OpenAI's model card warns that output can
include words not spoken and that quality varies by language; rights-cleared,
self-authored audio and language-stratified quality measurements are required
before support is advertised.

Kotoha's API declares `kotoha_audio_chunk` and `kotoha_submit_audio`, but the
Android implementation currently returns `KOTOHA_UNSUPPORTED_CAPABILITY`. A
Kotoha route therefore needs an actual backend and model-package integration,
as well as bounded file decoding/resampling, cancellation, privacy and
acceptance work. Upstream's Android example and C API do not establish Kotoha's
API 35 `arm64-v8a`/`x86_64` or 16 KB page-size behavior;
`tools/android_16kb.py` must check the final candidate artifact.

Decision: retain Whisper as a candidate for a bounded, separately
user-managed, offline prototype, not as a current product route or dependency.
First establish exact model terms and a shared native-model resource strategy.
The current `resourceModelRetentionBudgetBytes` default is a soft Android
model-retention threshold over measured backend model-buffer bytes, not a hard
inference-memory cap or total process-memory limit. The separate
`resourceHostMemoryBudgetBytes` policy has no Android process-byte observation
today and therefore does not enforce a process-memory limit. The exact Android
PLaMo probe reports 570,517,504 `CPU_Mapped` model bytes
(`vcs-read/974c4a99bd854239b15f3fa02595cd10`); this is not a release or
co-residency measurement, and the pending F34 lifecycle work remains required.
No model, dependency, route or default retention policy changes are made here.

Sources: [whisper.cpp v1.9.5](https://github.com/ggml-org/whisper.cpp/tree/d1be6fde11ac6e0407606b4e42fe72d34add8037),
[its license](https://raw.githubusercontent.com/ggml-org/whisper.cpp/d1be6fde11ac6e0407606b4e42fe72d34add8037/LICENSE),
[its model documentation](https://github.com/ggml-org/whisper.cpp/blob/d1be6fde11ac6e0407606b4e42fe72d34add8037/models/README.md),
[OpenAI Whisper README](https://github.com/openai/whisper/blob/86098128c0b4f24f0e2aa2994de830614b474227/README.md),
[OpenAI license](https://github.com/openai/whisper/blob/86098128c0b4f24f0e2aa2994de830614b474227/LICENSE),
and [OpenAI model card](https://github.com/openai/whisper/blob/86098128c0b4f24f0e2aa2994de830614b474227/model-card.md).
The separate [Hugging Face model card](https://huggingface.co/openai/whisper-tiny)
identifies its repository license as Apache-2.0.

## Evidence and future gates

`ios/RunnerTests/RunnerTests.swift` contains boundary tests for shared locale
matching, file size and duration, on-device request configuration, cancellation,
and timed synthetic-speech transcription, including the final segment ranges
and timestamps returned to the editor. `macos/RunnerTests/RunnerTests.swift`
tests its byte/duration/cancellation bounds and temporary-file cleanup, plus
synthetic Speech when authorization, an English voice and on-device support are
already available. The iOS synthetic test similarly skips when the simulator
lacks authorization, a voice or on-device Speech support. Native tests use
generated synthetic movies to cover iOS AVFoundation audio extraction with a
single track and fail-closed no-audio or multiple-track cases. These tests do
not establish physical-device behavior, broad locale coverage, recognition
quality, battery use or sustained performance.

Any additional recognizer, model or media codec must be evaluated as an actual
Kotoha route, not adopted from upstream claims alone. Its exact code, model and
codec dependency closure and terms must meet
[`dependency_policy.json`](specs/dependency_policy.json). Acceptance must
also establish the route's real on-device/network behavior, lifecycle and
cancellation, resource use on supported targets, and quality on a rights-cleared
corpus. The product-level requirements and measurements are defined by the
[design](kotoha_design.md) and
[acceptance matrix](appendices/acceptance_matrix.md); this audit does not claim
those broader routes are implemented.
