# Resource-control audit (F34)

## Current Android translation path

The supported Android translation path uses the user-supplied PLaMo 3 Translate
0.8B package for English ↔ Japanese on API 35+ `arm64-v8a` and `x86_64`. The
authorized emulator run `52964370818` passed package import and real app-route
translation. The later run `52980462668` on SHA
`6f3a0eaf62f4ce67e75bf68dd3a28e53f4ee4fd0` also passed selected-folder import
and real-model translation and produced F01 results (`vcs-read/9305159d064a455c9d9d3ac7f038dc08`,
`vcs-read/5b4a2fda4b0a4797bbeff07a1ae25276`). These are emulator observations,
not physical-device coverage or F34 acceptance.

`ResourceController` is an in-memory policy contract created per workspace
screen. It accepts configured shared budgets, queue depth, idle duration and a
quality-policy label. Android workspace admission now reads system low-memory,
power-save and thermal-status observations before admission and again at each
native translation dispatch boundary, including a retry or the next batch
item. A known low-memory signal or a signal meeting the configured policy
returns retreat without admitting or dispatching that job; unavailable values
remain unknown. The late native `ActivityManager.MemoryInfo.lowMemory` refusal
remains in place as an independent guard. The controller still does not measure
memory, cancel jobs, load or unload native resources, or infer device support.

The Android observation adapter reads `ActivityManager.MemoryInfo.lowMemory`
and `PowerManager.isPowerSaveMode`. It reads thermal status on API 29+ and
preserves unavailable status as unknown. The Android translation route itself
requires API 35+. The adapter does not report process RSS as model memory;
Android does not expose this path's model-only host or accelerator allocation.
It also has no measured system compute-load or job-priority signal, so those
controller inputs remain unknown rather than being inferred.

Build-time Dart defaults are 512 MiB shared host budget, 256 MiB accelerator
budget, four admitted jobs, 30 seconds idle, and the `balanced-v1` quality
label. They are policy values, not validated device limits. The default
thermal retreat threshold is `critical`; `off` disables that check. The
threshold, low-power response, saturated-load response and background-priority
response are build-configurable. Low-power mode alone does not block an
explicitly started job by default; a positive system-low-memory observation
always requests retreat. The configured byte budgets only act on matching
caller-provided byte observations; this Android adapter supplies none.

## Memory and teardown evidence

The retained emulator artifact
`android-plamo-workspace-1/plamo-workspace-metrics.csv`
(`vcs-read/6cef2923f485417e94c3d849ea1d0c45`) records process RSS around two
translation routes:

| Direction | RSS before (bytes) | Peak before (bytes) | RSS after teardown (bytes) | Peak after (bytes) | First nonblank (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| en → ja | 540356608 | 562040832 | 646848512 | 1253519360 | 22740 |
| ja → en | 581292032 | 1253519360 | 635457536 | 1274519552 | 20907 |

These are process-wide emulator readings. Starting RSS exceeds the configured
512 MiB host budget and after-teardown RSS is higher than before; neither fact
identifies model-only allocation or proves release. The readings are not passed
to the controller. Each native translation call still creates a runtime,
engine and job, then tears them down before reporting success. The verified
package lease closes only after teardown is confirmed; uncertain teardown
retains ownership. The native shared library remains loaded in the process.
The native backend's `MEMORY_BUDGET_BYTES` is zero because it cannot enforce a
nonzero hard cap. The second sample starts with the first sample's process
high-water mark and raises it by 21000192 bytes.
There is no model cache or idle timer, and controller release/reload decisions
are not evidence of measured native release or a subsequent native reload.

## F34 status

This slice establishes bounded Android observations and applies configured
retreat policy before native dispatch while preserving the late low-memory
guard and eager teardown. It does not establish shared model-memory budgets,
accelerator use, system load or job-priority observations, release/reload
measurements, or broad device readiness. F34 remains open: the design's
acceptance evidence still requires exact-app/configuration measurements for
resource behavior and a measured release followed by a real subsequent reload
for each platform being claimed. Emulator results do not establish
physical-device performance, support or release acceptance.
