# Distribution evidence gates (F38)

This note records the evidence boundary for design §22's quality/distribution
stage and acceptance-matrix item F38. It is a status record, not a release
announcement, signing manifest, bill of materials or acceptance result.

## Rule

No Kotoha build is described as a release, signed artifact, verified platform
package or shipped translation product until all of the following are retained
together:

1. the exact artifact and its signature/signing identity for the target platform;
2. the selected dependency graph at the built revision, with source, licence and
   notice evidence for every component actually linked or bundled;
3. an acceptance record matching the documented capability table, using the
   same model and engine identities as the artifact;
4. the save-format conversion, update/restore and local-diagnostics results for
   that artifact; and
5. user-facing operating instructions that describe only capabilities present
   in that artifact.

A design validator, a debug build, an isolated candidate probe, a manually
requested CI run or an evidence-only audit does not satisfy any of these gates.

## Current boundary

The first runnable interface is a manual text workspace. It performs no
automatic translation. No engine or model is adopted; candidate findings stay
evidence-only in `design/translation_route_audit.md`. Persistence is disabled,
and the v2 text workspace format is an in-memory export/restore path rather than
encrypted saved storage. `README.md` records the validated native CI profiles
and the unobserved physical-device, OEM-launcher, accessibility and
task-switcher behaviour. CI builds validation apps, not signed release
artifacts.

## Open gates

- **Signing and artifacts:** no retained signed release artifact or signing
  identity is available for any platform.
- **Dependency and notice closure:** `design/specs/dependency_policy.json`
  defines acceptable and excluded code licences, but the exact linked-source
  list, complete notice set and distribution bundle for a selected engine are
  not proven. Candidate probes in
  `design/archive/engine_probe.md` and
  `design/translation_route_audit.md` are not selected builds.
- **Capability/acceptance correspondence:** the matrix in
  `design/appendices/acceptance_matrix.md` describes what must be checked; the
  quality/distribution row has no artifact-bound acceptance record.
- **Save, update and restore:** encrypted save/reopen and update/restore are not
  implemented or verified. The existing v2 text-format tests do not substitute
  for persistent-storage evidence.
- **Diagnostics and instructions:** local diagnostics and user-facing operating
  instructions must be checked against the final artifact; current README
  limits are not a release manual.

## Decision

Distribution claims remain fail-closed. These gates can be closed only by a
matching retained artifact, dependency/notice bundle and acceptance record; a
new audit sentence or CI success does not close them by itself.
