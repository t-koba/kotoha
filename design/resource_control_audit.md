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
control the Android route.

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

On the last published probe head, SHA
`8bef6c4ecebbe5538e6ea7a99217285c9fd70648`, authorized run `53093867136`
passed selected-folder import and real-model translation
(`vcs-read/df42f8847a284fb69408c3690248c473`,
`vcs-read/d8289c578f284109943833b5e82fc459`). The separate resource probe
reached `no_alloc_estimate` and remained `started` before process exit
`native_crash`, status code 6 (`vcs-read/ab8487baccab4c59ae9ddbf776e335a4`,
`vcs-read/a94448bffc034db99046113f60207bd7`); its failure summary has no
classified cause (`vcs-read/6eb4ab55ca3b42b380fc88c6338d37e7`). It produced no
native buffer report. The load-mode adjustment above has not yet run on the
authorized emulator. Do not infer OOM, exact memory at death, or crash cause.
Native `MEMORY_BUDGET_BYTES` remains `0L`; no nonzero hard memory cap is
enforced.

## F34 status

The Android route still uses advisory low-memory, power-save and thermal
observations, a late native low-memory guard, per-job native teardown, and the
previously observed subsequent-model reload. The model probe has not produced
allocation totals or a measured release delta; its last published run ended in
an unclassified native crash before the report was retained, and the candidate
no-allocation load-mode adjustment still needs an exact authorized run. F34
remains open: shared byte budgets and queue policy are not validated against
observed resources; background/configured-idle release and reload are not
measured; and host/accelerator memory, load, and priority signals remain
unavailable. Process RSS, backend-buffer sizes, and source-level control-flow
inspection do not establish physical-device performance, support, or release
acceptance.
