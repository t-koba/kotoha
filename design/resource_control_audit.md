# Resource-control audit (F34)

## Current implementation

`lib/resource_controller.dart` is a pure in-memory contract. It records one
caller-reported lifecycle state, one logical model-reference flag, one queue
depth and a reload-needed flag. Budgets, maximum queue depth, idle duration and
a caller-selected quality-policy label come from `ResourceConfig`; no threshold
is hidden in the controller. Advisory thermal, power, load and priority values
come from the caller as `ResourceObservation`, and unknown values are never
inferred. Null is the only absence marker for memory readings; negative byte
counts are rejected rather than treated as under budget. Known pressure makes
`observe` advise `retreat` and makes `requestJob`
return `retreat` without admitting. An admitted `requestJob` returns a
`ResourceAdmission` carrying the decision plus an opaque per-job completion
handle; any other decision carries a null handle. Completion requires the
exact handle (`completeJob(handle)`), may arrive in any order, and releases
only after the last admitted model-requiring job completes: a null,
foreign, repeated or otherwise unknown handle is refused fail-closed as
`invalidTransition` without changing state. A release is requested by an
explicit background transition or a caller-supplied idle interval at or
beyond the configured duration, but is deferred while a model-requiring job
is admitted: the last such job reports the release on completion, and new
model-requiring jobs are refused until the reference is released. A reload
needs explicit acknowledgement.

`lib/lifecycle_resource_bridge.dart` maps `resumed` to a foreground report and
`paused`, `hidden` and `detached` to a background report. `inactive` and unknown
states are no-ops. The workspace checks this state before each native translation
batch. An admitted batch can finish and release its resources, but if a retry
or another batch is needed while in the background, the translation stops
without applying partial text. `lib/editor_config.dart` exposes policy values.

This is contract integration, not F34 closure. No engine or model is loaded or
unloaded here; nothing measures memory, reads sensors, starts timers, uses
platform channels, cancels jobs, renders widgets or accesses the network. The
quality-policy label is reported verbatim and is not a quality, responsiveness,
power or support claim.

## Evidence still required to close F34

1. A selected and adopted engine/model path with an exact source, build graph,
   linked-source list and artefact, so the reference being released is
   identifiable. No candidate currently passes that gate.
2. Measured host and accelerator memory before and after release on each
   platform for which release is claimed, with the configured budgets, the
   measurement method and the raw observations retained.
3. Caller-provided thermal, power, load and priority signals with their platform
   source and observed values; absence of a signal stays unknown. No advisory
   sensor path is installed today.
4. Measured background and idle release: a real lifecycle transition and a real
   elapsed interval at or beyond the configured value, not a synthetic call to
   `enterBackground` or `observeIdle`.
5. A reload record showing that the next model-requiring job after a foreground
   return or idle release actually reloads the model before admission, and that
   acknowledgement corresponds to that reload.
6. An artefact-bound acceptance-matrix entry tying the retained measurements,
   configuration and build to the released application, rather than to unit
   tests or a debug build.

## Recorded contract steps

- `b5cee7c4` introduced `ResourceController` with explicit budgets, queue,
  background, idle and reload-transition decisions; 10 targeted tests passed.
- `6be7bff7` introduced the lifecycle bridge and configuration; six targeted
  tests, `dart analyze` and the 119 design-contract checks passed.
- `e738ddc` made known advisory pressure refuse admission; 11 targeted tests,
  `dart analyze` and the 119 design-contract checks passed.
- `41587ea` deferred a requested release until admitted model jobs complete, so a caller is not told to unload under a live job; 15 targeted controller tests, six bridge tests, `dart analyze` and the 119 design-contract checks passed.

Exact-SHA CI on the earlier evidence snapshots validates those snapshots only.
It does not supply any of the measured, platform or artefact evidence listed
above, and no statement here claims F34 completion.
