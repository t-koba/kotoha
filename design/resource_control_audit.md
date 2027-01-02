# Resource-control audit (F34)

## Android policy and behavior

The Android evidence route uses the user-supplied PLaMo 3 Translate 0.8B
package for English ↔ Japanese. The authorized API-35 x86_64 inference run
`53295461183` on snapshot
`0fa190a831cdc66ed47441238ea36d17a0d0638dc566678d65e6c1de10fd71af` (SHA
`bdf41f8cb62b14e673e06cabf4a08f81d76c79a6`) passed selected-folder import and
real-model translation, including the revised Activity background/foreground
handshake below. This is emulator evidence, not physical-device coverage,
general device support, or full F34 acceptance.

`ResourceController` is an in-memory policy contract created per workspace.
Callers provide shared host/accelerator budgets, queue limit, idle period and
advisory observations. The controller does not measure memory, compute load,
thermal state or power; it does not load/unload native resources or cancel
calls. Android supplies system-low-memory, power-save and thermal observations,
but no host/accelerator byte counts, load or priority. Unknown observations
remain unknown. On API 29+ the adapter reads
`ActivityManager.MemoryInfo.lowMemory`, `PowerManager.isPowerSaveMode` and
thermal status. The native worker checks Android low-memory again immediately
before dispatch; neither process RSS nor system-wide `availMem` is treated as
model allocation.

The Android workspace has one volatile, session-scoped Battery Saver choice:
allow an explicit request (the default), or pause new calls when Android
reports power-save mode. A deployment with
`KOTOHA_RESOURCE_RETREAT_IN_LOW_POWER=true` fixes the pause and disables the
user override. The choice does not change model or generation settings; it
does not cancel in-flight work or claim an energy, speed or quality benefit.
Package import/terms acceptance remains separate from per-session consent, and
generated text stays pending review until the user explicitly saves it.

Build-time defaults are a 512 MiB shared host budget, 256 MiB accelerator
budget, four admitted jobs, 30 seconds idle and a separate 512 MiB native
model-retention threshold. These are policy values, not measured device limits.
Android currently supplies no process-memory-byte or accelerator-byte
observation to `ResourceController`, so the shared byte budgets do not enforce
those resources there. The model-retention threshold applies after a job to
model-buffer bytes reported by the pinned llama.cpp backend while the per-job
context exists. A missing or invalid measurement releases the model. This
threshold does not cap model loading, context/compute buffers, process RSS or
first-job admission.
`MEMORY_BUDGET_BYTES` is `0L`, so no nonzero native hard memory cap is enforced.
Thermal retreat defaults to `critical`; `off` disables it. A positive
system-low-memory observation requests retreat. The low-power, saturated-load
and background-priority thresholds are configurable, but Android currently
provides no load or priority observation. There is no alternate translation
route or measured quality/performance trade-off to support a
response/quality/power preset.

## Native model lifecycle

`LocalTranslationRuntimePlugin` serializes Android native ownership on a
process-wide executor. It opens a verified package lease for each job and may
reuse one exact-identity resident model. The identity binds manifest, model,
terms, provenance, weight digest and size; changing the retention budget also
recreates the runtime so its policy cannot go stale. A successful job may keep
the model only when measured backend model-buffer bytes are known and within
the threshold; each job's context and prompt/KV state remain per-call. After
job teardown, the package session and lease remain only when the native model
is actually retained; over-budget or unknown measurements release both before
the translation result returns. Failed or cancelled work, idle/background
transitions, pressure and engine detach also request release. An active job
defers teardown until its context drains. New work waits for release
completion; uncertain teardown keeps ownership and the lease live and fails
future work closed.

## API-35 emulator evidence

The default-threshold route in run `53295461183` used 536,870,912 host bytes,
268,435,456 accelerator bytes, four admitted jobs and 30 idle seconds. Its
per-direction artifact
(`vcs-read/67259865cecb4a5684f87f2f68ba47bd`) records process-wide RSS and
native counters:

| Direction | RSS before (bytes) | RSS after teardown (bytes) | First nonblank (ms) | Model acquire/release | Context acquire/release | Live model/context |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| en → ja | 549474304 | 644382720 | 21876 | 1 / 1 | 1 / 1 | 0 / 0 |
| ja → en | 582569984 | 639029248 | 19976 | 1 / 1 | 1 / 1 | 0 / 0 |

The configured host threshold is below the measured 570,517,504-byte
`CPU_Mapped` model buffer and 573,126,848-byte weight file, so this route
shows cold per-job acquire/release. RSS is process-wide, is not fed to
admission, and does not measure model-only bytes or release.

The retention pass in the same run used a 1,073,741,824-byte host threshold,
268,435,456 accelerator bytes, four admitted jobs and 10-second idle policy.
That threshold exceeds both the measured model buffer and the weight file, so
the historical run remains lifecycle evidence but does not distinguish the
current measured-buffer policy from the former file-size proxy. Its artifact
(`vcs-read/454316211c9e4c6dba152959703ea301`) shows warm reuse across
directions and per-call context teardown:

| Direction | RSS before (bytes) | RSS after job (bytes) | First nonblank (ms) | Model acquire/release/live | Context acquire/release/live |
| --- | ---: | ---: | ---: | ---: | ---: |
| en → ja | 564187136 | 1242382336 | 20359 | 1 / 0 / 1 | 1 / 1 / 0 |
| ja → en | 1229115392 | 1226870784 | 16394 | 0 / 0 / 1 | 1 / 1 / 0 |

The retained route's stage artifact (`vcs-read/d749ac418e4a4fb49ee4074f2f4b2eb9`)
records both directions and all job-stage markers. The separate default route
artifact (`vcs-read/1dd67fc5af154986bd09dafc9834ed8a`) records both directions
through result return and job completion.

The earlier run `53278619034` also asserted idle and Flutter memory-pressure
release/reacquisition, but injected `AppLifecycleState.paused`; it did not
establish Android Activity background behavior. Run `53295461183` replaces that
injection with a host/test sentinel handshake: CI sends `KEYCODE_HOME`, waits
for observed Flutter pause and native release, then foregrounds the existing
`singleTop` `MainActivity`. The test requires observed pause/resume callbacks;
the app keeps the resume marker until the host writes its acknowledgement,
then reacquires on the returning job. The exact run passed. This establishes
the tested API-35 emulator path only, not physical-device lifecycle behavior.

The separate native buffer probe in earlier run `53278619034` passed with
status `ok` (`vcs-read/75fe1508e5c14676b712160279c7e34b`) and a passed
instrumentation case (`vcs-read/3b38a9e99e174b0cbf55374d60ff1581`). Its numeric
report (`vcs-read/35e973c2dda64aef8c741b2d5b10f76a`) recorded a 570,517,504-byte
`CPU_Mapped` model buffer, a 4,194,304-byte CPU context buffer and a
59,251,712-byte CPU compute buffer; the `no_alloc` estimate returned the same
sizes. Process RSS before/with-context/after-teardown was 155,045,888 /
853,655,552 / 253,505,536 bytes for allocation and 253,767,680 / 286,412,800 /
254,160,896 bytes for the estimate. These are API-35 emulator observations,
not physical-device values or resident model-only bytes. The probe is compiled
only with `kotohaRuntimeInstrumentation=true`. At the pinned llama.cpp
revision, private C++ `llama_context::memory_breakdown()` and
`llama_model::memory_breakdown()` report backend-buffer sizes; `no_alloc`
values are estimates. Neither pass establishes OS residency, allocator
overhead or a release delta. Android's `ActivityManager.MemoryInfo.availMem`
is system-wide available memory; public `llama_model_size` is total tensor
bytes, not resident allocation.

## Remaining F34 acceptance

API-35 evidence confirms the default cold route, warm reuse under an
explicit 1 GiB threshold, per-job context teardown, idle and Flutter pressure
assertions, and the host-driven Activity background release/resume and
reacquisition handshake. The runtime now uses measured native model-buffer
bytes for post-job retention, but those bytes do not govern first-job
admission or bound context/compute allocations. Android does not provide
load/priority observations, accelerator memory remains unobserved, and shared
resource policy is not validated across workloads or physical devices.
Response/quality alternatives and measured energy or quality trade-offs remain
absent. Keep F34 open; do not present emulator RSS or policy evidence as broad
support, total process-memory control, translation quality, performance, or
energy savings.
