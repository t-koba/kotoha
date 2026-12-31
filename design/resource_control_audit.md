# Resource-control audit (F34)

## Current Android path

The supported Android translation path uses the user-supplied PLaMo 3 Translate
0.8B package for English ↔ Japanese on API 35+ `arm64-v8a` and `x86_64`. The
authorized emulator run `52964370818` passed package import and real app-route
translation. The later authorized emulator run `52980462668` on SHA
`6f3a0eaf62f4ce67e75bf68dd3a28e53f4ee4fd0` also passed the selected-folder
import and real-model translation cases and produced F01 results
(`vcs-read/9305159d064a455c9d9d3ac7f038dc08`,
`vcs-read/5b4a2fda4b0a4797bbeff07a1ae25276`). These are emulator observations,
not physical-device coverage, and do not establish F34 acceptance.

`ResourceController` is an in-memory policy contract created per workspace
screen. It accepts caller-supplied budgets, queue depth, idle duration and
quality-policy label, and it can consume caller-supplied observations. Current
workspace admission passes no observation, so the configured host and
accelerator memory budgets do not yet constrain a real Android job. The
controller's queue is not a process-wide resource budget. `LifecycleResourceBridge`
reports Flutter lifecycle transitions; the workspace avoids starting another
chunk after backgrounding. Neither component measures sensors or memory, uses
an idle timer, nor loads or unloads native resources.

The Android plugin separately owns one native job at a time. For each app
translation call it opens the verified weight lease, creates a runtime and
engine, submits the job, and destroys the job, engine and runtime before
returning success. The package lease is closed only after native teardown is
confirmed; uncertain teardown fails the call and retains ownership. The native
shared library itself remains loaded in the process. Immediately before native
submission, the plugin checks `ActivityManager.MemoryInfo.lowMemory` and refuses
when Android reports low memory. That OS pressure check is separate from the
Dart budgets. The native backend's `MEMORY_BUDGET_BYTES` is explicitly zero
because it cannot enforce a nonzero hard cap.

Build-time Dart defaults are 512 MiB host memory, 256 MiB accelerator memory,
four admitted jobs, 30 seconds idle and the `balanced-v1` quality-policy label.
They are configured values, not validated device limits; no accelerator
observation or model-specific memory limit is available. The exact-SHA
workspace metrics artifact,
`android-plamo-workspace-1/plamo-workspace-metrics.csv`
(`vcs-read/6cef2923f485417e94c3d849ea1d0c45`), records process RSS before
translation dispatch, the process high-water mark before and after the route,
and current RSS after native teardown:

| Direction | RSS before (bytes) | Peak before (bytes) | RSS after teardown (bytes) | Peak after (bytes) | First nonblank (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| en → ja | 540356608 | 562040832 | 646848512 | 1253519360 | 22740 |
| ja → en | 581292032 | 1253519360 | 635457536 | 1274519552 | 20907 |

Both starting RSS values already exceed the configured 536870912-byte host
budget, and current RSS after teardown is higher than before in both samples.
The second sample begins with the first sample's process high-water mark and
raises it by 21000192 bytes. These are process-wide emulator diagnostics, not
model-only use or proof of memory release; they provide no accelerator-memory
observation or device claim. The route records the numeric configured budgets,
queue depth and idle duration alongside RSS, but this run confirms that these
Dart settings do not constrain the real Android job.

## Evidence still required for F34

- The exact-run RSS observations are retained and inspected above. They
  measure the whole Android process, not model bytes, and show that current RSS
  remains above the configured host budget after native teardown; no accelerator
  memory is observed. The native low-memory refusal is not a substitute for
  enforcing the configured Dart budget.
- The existing low-memory refusal is not a measured memory budget. Thermal
  status, power-save state, compute load and job priority are not observed by
  the controller. Missing signals must remain unknown. Android exposes thermal
  status only on API 29 and later; the current plugin does not read it.
- The native path tears down after each translation call, but no test records a
  real lifecycle transition, configured idle interval, measured post-teardown
  state, and subsequent native reload as one acceptance sequence. The
  controller's reload acknowledgement alone is not evidence that a load
  occurred. There is no model cache or idle timer to claim as implemented.
- Any future resource policy must use caller-configured thresholds, preserve
  the existing Android low-memory refusal, and leave unknown sensor values
  unknown. The emulator run cannot select universal memory, thermal, power or
  device thresholds.
- F34 acceptance still needs retained measurements tied to the exact app and
  configuration for each platform being claimed. The authorized emulator
  observations do not establish physical-device performance, support or
  release acceptance.
