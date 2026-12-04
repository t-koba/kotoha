# ASR route audit

## Current Kotoha state

Kotoha has no adopted speech-recognition route or sherpa-onnx dependency. The
current text workspace remains manual; the audio and recognition requirements
are described in the design and acceptance matrix, not delivered by this
candidate audit.

## sherpa-onnx candidate (evidence only, not adopted)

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

The root `LICENSE` at that same revision begins with the Apache License 2.0
text (receipt `8bf839d9e28606f2a32f62c27000876847595798b6ecc86b2396078f3dd1626c`,
SHA-256 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`).
This identifies only the upstream root licence text; it does not clear any
selected Flutter binding, native library, provider, toolchain or model.

## Gates before any adoption

- Pin and inspect the exact Dart/Flutter binding source and version, build
  graph, linked native artefacts, ABI coverage, transitive dependency terms and
  notice obligations under `design/specs/dependency_policy.json`.
- Select a separately user-managed model and resolve its own terms, language
  coverage and consent flow; do not bundle weights or fetch them automatically.
- Demonstrate real inference, offline load/reload, cancellation, lifecycle and
  resource-control integration, accessibility, and failure behavior on the
  selected target. Upstream matrices do not establish any of these for Kotoha.
- Measure recognition quality with rights-cleared speech data, declared
  language/noise conditions, fixed decoding and normalization, and raw plus
  versioned normalized metrics before making any quality claim.
- For tonal or diacritic-sensitive orthographies, make the distinction-
  preserving WER/CER the primary score; label any tone-stripped score as a
  separate diagnostic, never the only quality score. FonBench (arXiv:
  [2612.04743v1](https://arxiv.org/html/2612.04743v1); fetched HTML receipt
  `b43c8b25cd51da316a2bb8cd7190ac0c16a67c3129d9b1d57381721bc214552b`,
  SHA-256 `424d4629c3e034eaade57b8d1ce3a9b08818a908d29254f74b7f818c029b3971`)
  reports its tone-free-trained control at 59.70% WER with tone and 12.29%
  after tone stripping on a private Fongbe test. This illustrates metric
  sensitivity on one corpus only; it is not Kotoha quality, device evidence,
  or clearance to use the underlying data.

Until those gates are met, sherpa-onnx remains a research candidate only: no
plugin pin, model acquisition, engine adoption, quality claim or platform claim
follows from this audit.
