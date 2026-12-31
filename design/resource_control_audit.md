# Resource-control audit (F34)

## Current Android path

The supported Android translation path uses the user-supplied PLaMo 3 Translate
0.8B package for English ↔ Japanese on API 35+ `arm64-v8a` and `x86_64`. The
authorized emulator run `52964370818` passed package import and real app-route
translation; it establishes neither physical-device coverage nor F34 acceptance.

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
observation or model-specific memory limit is available. The latest authorized
workspace metrics artifact, `android-plamo-workspace-1/plamo-workspace-metrics.csv`
(`vcs-read/ed348b502bfa4c03bb8f0ae35c9a018e`), records process high-water RSS
before and after the two emulator translations. Those values are process-wide
diagnostics, not model-only use, confirmed memory reduction or device claims.
The route test now also records current process RSS around dispatch and after a
successful native teardown, plus the numeric configured budgets, queue depth
and idle duration. This is fixed-schema evidence for the next authorized run;
no results from that revised measurement are available yet, and no RSS decrease
is required or implied.

## Evidence still required for F34

- Retain and inspect the new exact-run RSS observations. They measure the whole
  Android process and cannot isolate model bytes; no accelerator memory is
  observed.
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
