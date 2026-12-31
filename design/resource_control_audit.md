# Resource-control audit (F34)

## Current Android translation path

The supported Android translation path uses the user-supplied PLaMo 3 Translate
0.8B package for English ↔ Japanese on API 35+ `arm64-v8a` and `x86_64`. The
authorized API 35 x86_64 emulator run `53001436486` on SHA
`ccf1ce3e9043bbe84686cb69514a73a1d2e9d4cb` passed the selected-folder import
and real-model translation evidence cases (`vcs-read/5952af430cb24f6baaa21e1d8e39a277`,
`vcs-read/4e573d9f37ab4187985a1523e58ba2cd`). These are emulator observations,
not physical-device coverage or F34 acceptance.

`ResourceController` is an in-memory policy contract created per workspace
screen. It accepts configured shared budgets, queue depth, idle duration and a
quality-policy label. Android workspace admission reads system low-memory,
power-save and thermal-status observations before admission and again at each
native translation dispatch boundary, including a retry or the next batch
item. A known low-memory signal or a signal meeting the configured policy
returns retreat without admitting or dispatching that job; unavailable values
remain unknown. The late native `ActivityManager.MemoryInfo.lowMemory` refusal
remains in place as an independent guard.

The Android observation adapter reads `ActivityManager.MemoryInfo.lowMemory`
and `PowerManager.isPowerSaveMode`. It reads thermal status on API 29+ and
preserves unavailable status as unknown. The Android translation route itself
requires API 35+. The adapter does not supply app-process RSS or available
system memory as model-only host or accelerator allocation. It also has no
measured system compute-load or job-priority signal, so those controller inputs
remain unknown rather than being inferred.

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

Run `53001436486`'s `android-plamo-workspace-1/plamo-workspace-metrics.csv`
(`vcs-read/676848a92be4425386034d551487b6f6`) records app-process RSS around
two successful translation routes:

| Direction | RSS before (bytes) | Peak before (bytes) | RSS after teardown (bytes) | Peak after (bytes) | First nonblank (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| en → ja | 541831168 | 567496704 | 630583296 | 1253253120 | 21636 |
| ja → en | 583737344 | 1253253120 | 629149696 | 1269547008 | 19988 |

Both routes used the recorded policy values of 536870912 host bytes,
268435456 accelerator bytes, four queued jobs and 30 idle seconds. Starting
process RSS exceeds the configured host budget, and RSS after teardown remains
higher than before. These process-wide emulator readings neither identify
model-only allocation nor prove release; they must not be treated as a budget
violation or as input to the controller. The native runtime's
`MEMORY_BUDGET_BYTES` remains zero because it cannot enforce a nonzero hard cap.

Each native translation call creates a runtime, engine and job, then tears them
down before reporting success. The verified package lease closes only after
teardown is confirmed; uncertain teardown retains ownership. The native shared
library remains loaded in the process. There is no model cache or idle timer,
and controller release/reload decisions are not evidence of measured native
release or a subsequent native reload.

## F34 status

This slice establishes bounded Android observations and applies configured
retreat policy before native dispatch while preserving the late low-memory
guard and eager teardown; the latest route run adds process-RSS measurements.
It does not establish shared model-memory budgets, accelerator use, system load
or job-priority observations, measured release/reload, or broad device
readiness. F34 remains open: acceptance still requires exact-app/configuration
measurements for resource behavior and a measured release followed by a real
subsequent reload for each platform being claimed. Emulator results do not
establish physical-device performance, support or release acceptance.
