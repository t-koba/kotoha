# Speech recognition route

## Current route

Kotoha currently exposes one speech-to-text route: user-selected audio files and
single-audio-track video files on iOS, through Apple's Speech framework. The
route is enabled in `Info.plist` by `KotohaAudioTextEnabled`; a missing or false
deployment value fails closed. There is no bundled ASR model or automatic model
download.

The picker accepts audio and standard movie/video UTTypes. The user selects one
file; Kotoha does not record microphone or live audio. Audio-only files use the
direct file path. For a movie, the native adapter takes a bounded streaming
snapshot of the selected file while holding its security-scoped coordinated
read access, then leaves that scope before asynchronous extraction. The
snapshot enforces the actual source byte count (16 MiB maximum) and is never
loaded wholesale into memory. The local snapshot is inspected with AVFoundation:
a movie without an audio track or with multiple audio tracks fails closed
instead of selecting an alternate language track. Its single audio track is
exported to a temporary M4A in an app-private unique temporary directory; that
directory is removed on success, failure, cancellation and engine detach.

Before submitting audio to Speech, the native adapter checks the source size
(16 MiB maximum) and duration (`KotohaAudioTextMaxSeconds`, currently 300
seconds). A source language must match a reported Speech locale exactly or have
exactly one matching base language; ambiguous and unsupported locales fail
closed. Speech authorization is requested only after file selection, and the
adapter checks that the recognizer is available and supports on-device
recognition before and after authorization. The request sets
`requiresOnDeviceRecognition = true`, disables partial results and returns
final transcript text only. There is no network fallback.

Kotoha keeps security-scoped access only while the selected file is being
validated, snapshotted or, for audio-only files, transcribed. It does not copy
the selected file into persistent storage; a file provider may stage the
selection under its own policy. A matching request ID cancels only the active
operation, including a pending AVFoundation export, releases access, removes
temporary files and ignores late results. Cancellation and recognition
failures do not apply text to the workspace.

This route does not provide microphone capture, live captions, subtitle
extraction, timestamps, speaker labels, translation timing, playback
synchronization or multi-track selection. Full F17/F18 acceptance remains open;
the related media requirements are in the
[acceptance matrix](appendices/acceptance_matrix.md).

## Evidence and future gates

`ios/RunnerTests/RunnerTests.swift` contains boundary tests for locale matching,
file size and duration, on-device request configuration, cancellation, and a
synthetic-speech transcription test. The transcription test skips when the
simulator lacks authorization, an English voice or on-device Speech support.
Native tests use generated synthetic movies to cover real AVFoundation audio
extraction with a single audio track, fail-closed movies with no audio or
multiple audio tracks, source size and duration bounds, and temporary directory
cleanup on success, failure and cancellation. Simulator tests do not establish
physical-device behavior, broad locale coverage, recognition quality, battery
use or sustained performance.

Any additional recognizer, model or media codec must be evaluated as an actual
Kotoha route, not adopted from upstream claims alone. Its exact code, model and
codec dependency closure and terms must meet
[`dependency_policy.json`](specs/dependency_policy.json). Acceptance must
also establish the route's real on-device/network behavior, lifecycle and
cancellation, resource use on supported targets, and quality on a rights-cleared
corpus. The product-level requirements and measurements are defined by the
[design](kotoha_design.md) and [acceptance matrix](appendices/acceptance_matrix.md);
this audit does not claim those broader routes are implemented.
