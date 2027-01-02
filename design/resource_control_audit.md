# Resource-control audit (F34)

## Current Android translation path

The supported Android translation path uses the user-supplied PLaMo 3 Translate
0.8B package for English ↔ Japanese on API 35+ `arm64-v8a` and `x86_64`. The
authorized API 35 x86_64 emulator run `53001436486` on SHA
`ccf1ce3e9043bbe84686cb69514a73a1d2e9d4cb` passed selected-folder import and
real-model translation (`vcs-read/5952af430cb24f6baaa21e1d8e39a277`,
`vcs-read/4e573d9f37ab4187985a1523e58ba2cd`). These are emulator observations,
not physical-device coverage or broad F34 acceptance.

`ResourceController` is an in-memory policy contract created per workspace
screen. It accepts configured shared budgets, queue depth and idle duration,
with advisory inputs from the caller. There is no quality/performance preset;
generation-token values remain separate build-time deployment settings. The
Android workspace offers a session-scoped Battery Saver choice: by default an
explicit translation request may proceed, while selecting pause defers new
native calls when Android reports power-save mode. A deployment that sets
`KOTOHA_RESOURCE_RETREAT_IN_LOW_POWER=true` fixes the pause and disables the
user override. Unknown power observations never block. The choice does not
change the model or generation policy and makes no quality or energy-savings
claim. Dart reads Android low-memory,
power-save and thermal status before
admission and again before each native dispatch, including batch retries; the
native worker also checks Android system low-memory immediately before
submitting a job. Unavailable observations remain unknown. The Android adapter
does not provide host or accelerator byte counts, compute load or job priority.
The configured host budget is therefore not a measured device limit or an
inference cap; it is a soft threshold deciding whether the native model may
remain cached after a successful job. The accelerator budget remains
unobserved. A model-requiring workspace job checks its exact admission handle
before and after asynchronous resource observations; foreign or completed
handles fail closed. Background/idle policy and Flutter's memory-pressure
callback request native release, and a later admission waits for release
completion before acknowledging a reload. Memory pressure is an advisory
cache-release signal, not a byte measurement. An active model job defers
teardown until completion and cannot dispatch another native call. The state
transition is connected to native ownership, but emulator evidence for the new
path is still required.

Build-time defaults are 512 MiB host budget, 256 MiB accelerator budget, four
admitted jobs and 30 seconds idle. These are deployment policy values, not
validated device limits. The session Battery Saver choice is volatile and
affects admission plus the next pre-dispatch check; an already running native
call is not cancelled, and a later call can be retried after the preference or
observed power state permits it. The design-required response/quality/power
prioritization remains incomplete: there is no alternate model or route, and
no measured quality or energy trade-off is exposed. Thermal retreat defaults
to `critical`; `off` disables it. Low-power mode alone does not block an
explicitly started job by default unless the user selects pause or deployment
policy requires it. A positive system-low-memory observation always requests
retreat. Thermal, low-power, saturated-load and background-priority retreat
choices are build-configurable, but the Android adapter has no load or priority
observation.
It reads `ActivityManager.MemoryInfo.lowMemory`,
`PowerManager.isPowerSaveMode`, and thermal status on API 29+. The current
adapter does not convert process RSS or system-wide available memory into
model-only allocation.

## Native lifecycle and memory evidence

`LocalTranslationRuntimePlugin` serializes all Android native ownership on a
process-wide executor. It opens and verifies a package lease for each job, then
uses one exact-identity resident runtime/engine when that package matches. The
identity includes manifest, model, terms, provenance, weight digest and size;
a changed identity replaces the old session before loading the new one. The
native engine retains only the `llama_model`, and only after a successful job
whose declared weight-file size is at or below the configured host-budget
threshold. Contexts and per-job references are not retained. Over-budget, failed
or cancelled jobs, idle/background transitions and engine detach release the
engine/runtime before closing the resident package lease. Uncertain native
teardown keeps ownership and the lease live and fails future work closed.

The historic opt-in `EvidenceRuntimeTest` run `53001436486` and the
`53103175499` route/resource observations used the default 512 MiB threshold,
which is below the measured 570,517,504-byte PLaMo model buffer. They therefore
showed per-job model/context acquire/release and a subsequent reload, not
retained-model reuse. They predate the process-wide retention path described
above and do not establish idle/background release or reacquisition for the
new implementation. The workspace installs the configured idle timer and
routes lifecycle and Flutter memory-pressure callbacks to native teardown. The
high-threshold API-35 route check asserts warm reuse, lifecycle/idle release,
simulated Flutter pressure release and reacquisition. Its simulated lifecycle
pause is not evidence of an OS-driven background transition; the updated route
check still needs an exact API-35 emulator run.

The run's
`android-plamo-workspace-1/plamo-workspace-metrics.csv`
(`vcs-read/676848a92be4425386034d551487b6f6`) records app-process RSS:

| Direction | RSS before (bytes) | Peak before (bytes) | RSS after teardown (bytes) | Peak after (bytes) | First nonblank (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| en → ja | 541831168 | 567496704 | 630583296 | 1253253120 | 21636 |
| ja → en | 583737344 | 1253253120 | 629149696 | 1269547008 | 19988 |

Both routes used 536870912 host bytes, 268435456 accelerator bytes, four
queued jobs and 30 idle seconds. Starting process RSS exceeds the configured
host budget, and RSS after teardown remains higher than before. These process-
wide emulator readings are not model-only allocation, are not fed to the
controller, and do not establish release. Android's
[`MemoryInfo.availMem`](https://developer.android.com/reference/android/app/ActivityManager.MemoryInfo#availMem)
is system-wide available memory and is explicitly not an absolute measure; it
is not a substitute for model allocation. The public pinned llama.cpp
[`llama_model_size`](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/include/llama.h#L661-L662)
reports total model tensor bytes, not resident or allocator bytes. The pinned internal C++ [`llama_context::memory_breakdown()`](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/src/llama-context.cpp#L4106-L4135)
separates model, context (memory and MoE cache), and compute backend-buffer
sizes by buffer type; its model component comes from
[`llama_model::memory_breakdown()`](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/src/llama-model.cpp#L2607-L2624).
With allocation enabled these are backend-buffer sizes; with `no_alloc`, the
upstream implementation reports simulated or estimated sizes instead. This is
a private API, not exposed by the public C header, and it does not establish
OS residency, process-wide allocation, allocator overhead, or a release delta.

The opt-in Android PLaMo evidence workflow runs the native buffer probe in a
separate instrumentation invocation from the real-model translation test. The
probe opens a fresh lease for the imported model and uses the same CPU,
512-token context, and 128-token batch in both passes. The allocation pass keeps
`llama_model_default_params()`'s `LLAMA_LOAD_MODE_AUTO`; the `no_alloc` estimate
uses `LLAMA_LOAD_MODE_NONE`. This is intentional: at the pinned llama.cpp
revision, [`llama_model_default_params()` selects `AUTO`](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/src/llama-model.cpp#L3660-L3678), and the [loader derives mmap use from that mode](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/src/llama-model-loader.cpp#L564-L565). `llama_model_base::load_tensors()` sets `use_mmap_buffer` and its [mmap-backed branch asserts `!ml.no_alloc`](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/src/llama-model.cpp#L1842-L1853), [under the mapped-buffer conditions](https://github.com/ggml-org/llama.cpp/blob/22d68b8ac3be9f81121b52268de6a8d094dacc07/src/llama-model.cpp#L2038-L2043). `NONE` disables mmap, and `no_alloc` disables lazy mapping, so the estimate does not enter that branch. The source condition is a plausible explanation for a no-allocation crash, not proof that the earlier runtime reached it.

The probe records backend-buffer totals by type plus process RSS before, with,
and after teardown. Its status distinguishes `not_reached`, `started`, `ok`
and `failed`; a failed probe is retained as diagnostic evidence without turning
a passing translation case into a probe-dependent inference failure. The
report contains numeric observations only, is validated before retention, and
does not feed admission or claim resident model bytes. It is compiled only
when `kotohaRuntimeInstrumentation=true`; ordinary app builds do not include
it.

The latest published probe head, SHA
`4cbba3a8934ea6b549bee458df2e5adb494f2211`, completed the authorized API 35
x86_64 emulator PLaMo run `53103175499`. Selected-folder import, the resource
probe and its retained report all passed (`vcs-read/b2abdbb57fbe4af1851c011d581e0794`,
`vcs-read/7a62485221954dc882ba04fedd4e9bbf`,
`vcs-read/3d3063871ab34c8d9dc6fbc9b96f8550`,
`vcs-read/a93e21bf7c8f4387b07c3e7932b07822`). The `AUTO` allocation pass
reported a 570,517,504-byte `CPU_Mapped` model buffer, a 4,194,304-byte CPU
context buffer and a 59,251,712-byte CPU compute buffer. The `NONE` no-allocation
estimate completed with corresponding CPU model, context and compute sizes of
570,517,504, 4,194,304 and 59,251,712 bytes. Process RSS before/with-context/
after-teardown was 155,242,496 / 853,839,872 / 253,677,568 bytes for actual
allocation and 254,070,784 / 286,416,896 / 254,210,048 bytes for the estimate.
These are API 35 emulator observations, not physical-device values or resident
model-only bytes. The earlier native crash remains unclassified; the later
success does not prove the load-mode change alone caused it.

The exact API-35 x86_64 PLaMo workflow run `53272734679` on SHA
`96e61d9b0a6f71fff9704ec691fbb968d2fabe84` completed the selected-folder
import and the default-threshold two-direction workspace route. Each direction
reported one model acquire/release and one context acquire/release, with zero
live models or contexts after the job; first-nonblank latency was 18,208 ms
(en-ja) and 16,272 ms (ja-en) (`vcs-read/69e0bdf970cb4c94896e250303244b7d`).
The route used the default 536,870,912-byte host threshold and therefore shows
cold per-job loading, not retained-model reuse. Process RSS rose after teardown
and is not a model-only release measurement.

The same workflow's high-threshold lifecycle test used a 1,073,741,824-byte
host threshold and 10-second idle policy. Its Flutter test command completed,
but the wrapper rejected the evidence: the route now has four en-ja and one
ja-en handler entries, emitting 35 fixed stage markers, while the collector
was capped at 32 and the wrapper still expected counts 2/1. The sanitized
retention stage summary was unavailable, so no reuse, idle/background release,
or memory-pressure release/reacquisition result is accepted from this run
(`vcs-read/09786556fe0543b584bf3fe50ffc6402`,
`vcs-read/c0ca51f97ebb494f8e7554fef81d3fc3`). The collector is now bounded at
64 markers, the exact expected counts are 4/1, and a focused test covers all
35 stages; a new API-35 run is still required to establish the lifecycle.

## F34 status

The Android route uses advisory low-memory, power-save and thermal
observations, a late native low-memory guard, the configured soft model-
retention threshold, and wired idle/background/memory-pressure release and
cold reload. Default-threshold API-35 route evidence shows per-job cold model
and context lifetimes; the retained-model branch remains unverified because
its bounded route-stage evidence was rejected before acceptance. The existing
resource report gives backend-buffer sizes and process RSS around explicit
load/teardown; neither is fed to admission or establishes model-only
allocation. Accelerator budget, load and priority signals remain unavailable.
`MEMORY_BUDGET_BYTES` remains `0L`, so no nonzero native hard memory cap is
enforced. F34 remains open until the corrected configured-threshold lifecycle
route passes on the API-35 emulator; that still would not establish physical-
device performance, support, or model-only release bytes.
