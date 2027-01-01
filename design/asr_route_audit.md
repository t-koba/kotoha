# Speech recognition route

## Current route

Kotoha currently exposes one speech-to-text route: user-selected audio files on
iOS, through Apple's Speech framework. The route is enabled in `Info.plist` by
`KotohaAudioTextEnabled`; a missing or false deployment value fails closed.
There is no bundled ASR model or automatic model download.

The user selects one audio file. The picker does not accept video and Kotoha
does not record microphone or live audio. Before submitting a file, the native
adapter checks its size (16 MiB maximum) and duration
(`KotohaAudioTextMaxSeconds`, currently 300 seconds). A source language must
match a reported Speech locale exactly or have exactly one matching base
language; ambiguous and unsupported locales fail closed. Speech authorization
is requested only after file selection, and the adapter checks that the
recognizer is available and supports on-device recognition before and after
authorization. The request sets `requiresOnDeviceRecognition = true`, disables
partial results and returns final transcript text only. There is no network
fallback.

Kotoha keeps security-scoped access only while the selected file is being
validated and transcribed. It does not copy the audio into its own persistent
storage; a file provider may stage the selection under its own policy. A
matching request ID cancels only the active operation, releases access and
ignores late results. Cancellation and recognition failures do not apply text
to the workspace.

This route does not provide microphone capture, live captions, video-track
extraction, timestamps, speaker labels, translation timing or playback
synchronization. Full F17/F18 acceptance remains open; the related media
requirements are in the [acceptance matrix](appendices/acceptance_matrix.md).

## Evidence and future gates

`ios/RunnerTests/RunnerTests.swift` contains boundary tests for locale matching,
file size and duration, on-device request configuration, cancellation, and a
synthetic-speech transcription test. The transcription test skips when the
simulator lacks authorization, an English voice or on-device Speech support.
Simulator tests do not establish physical-device behavior, broad locale
coverage, recognition quality, battery use or sustained performance.

Any additional recognizer, model or media codec must be evaluated as an actual
Kotoha route, not adopted from upstream claims alone. Its exact code, model and
codec dependency closure and terms must meet
[`dependency_policy.json`](specs/dependency_policy.json). Acceptance must
also establish the route's real on-device/network behavior, lifecycle and
cancellation, resource use on supported targets, and quality on a rights-cleared
corpus. The product-level requirements and measurements are defined by the
[design](kotoha_design.md) and [acceptance matrix](appendices/acceptance_matrix.md);
this audit does not claim those broader routes are implemented.
