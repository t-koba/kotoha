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
screen. It accepts configured shared budgets, queue depth, idle duration and a
quality-policy label. Dart reads Android low-memory, power-save and thermal
status before admission and again before each native dispatch, including batch
retries; the native worker also checks Android system low-memory immediately
before submitting a job. Unavailable observations remain unknown. This adapter
does not provide host or accelerator byte counts, compute load or job priority,
so the configured byte budgets and those advisory inputs do not currently
control the Android route. A model-requiring workspace job checks its exact
admission handle with the controller before and after each asynchronous
resource observation; foreign or completed handles fail closed. A background
release request therefore prevents an already admitted multi-call job from
submitting another native call after a quick resume; an in-flight call may
settle, and later work requires a fresh
admission. This proves dispatch gating, not native model release or memory
reclamation.

Build-time defaults are 512 MiB host budget, 256 MiB accelerator budget, four
admitted jobs, 30 seconds idle and `balanced-v1`. They are policy values, not
validated device limits. Thermal retreat defaults to `critical`; `off` disables
it. Low-power mode alone does not block an explicitly started job by default;
a positive system-low-memory observation always requests retreat. Thermal,
low-power, saturated-load and background-priority retreat choices are
build-configurable, but the Android adapter has no load or priority observation.
It reads `ActivityManager.MemoryInfo.lowMemory`,
`PowerManager.isPowerSaveMode`, and thermal status on API 29+. The current
adapter does not convert process RSS or system-wide available memory into
model-only allocation.

## Native lifecycle and memory evidence

For each product translation call, `LocalTranslationRuntimePlugin` opens a
package lease, creates a native runtime and engine, submits a job, and waits for
its terminal event. `kotoha_runtime.cpp` loads a `llama_model` and context for
the job; scoped native owners free them when inference returns. The plugin then
destroys the job, asset reference, engine and runtime and closes the package
lease before replying. If teardown is uncertain, it retains ownership and
returns a teardown failure. The shared JNI library remains loaded in the
process, but there is no persistent model cache.

The opt-in `EvidenceRuntimeTest` exercised two sequential real PLaMo direction
jobs in run `53001436486`. Each submitted native job loads its own model and
context; the test's later direction therefore requires a fresh native model
load after the preceding job's model/context owners have been destroyed. This
is evidence of a subsequent native reload on that emulator, not evidence of a
background transition, configured-idle timer, or measured memory release. The
Dart controller's release/reload flags describe policy state; they are not a
measurement of native allocation. The application does not call
`ResourceController.observeIdle`, and no idle timer is installed.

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

## F34 status

The Android route still uses advisory low-memory, power-save and thermal
observations, a late native low-memory guard, per-job native teardown, and the
previously observed subsequent-model reload. The new resource report gives
backend-buffer sizes and process RSS around explicit load/teardown, but it does
not measure a background or configured-idle transition or feed observations
into admission. Host/accelerator budgets and queue policy are not validated
against observed resources; load and priority signals remain unavailable.
`MEMORY_BUDGET_BYTES` remains `0L`, so no nonzero native hard memory cap is
enforced. F34 remains open until shared budgets, safe background/configured-idle
release and reload are integrated and measured. Process RSS, backend-buffer
sizes, and source-level control-flow inspection do not establish physical-device
performance, support, or release acceptance.
