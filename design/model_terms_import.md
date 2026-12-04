# Android model-package terms review (initial increment)

Android uses the system SAF directory picker with a temporary read-only grant;
Kotoha never requests or takes persistable URI permission. The plugin keeps the
selected tree URI only in volatile state and drops that reference when released,
replaced by a new selection, or detached. It does not call
`Context.revokeUriPermission(Uri, int)`: Android 15 `Context.java` documents that
overload as removing matching grants for any package and grant mechanism, so it
could revoke another app's matching access. The target-package overload is not
equivalent; its documented scope excludes activity-launch and other
non-`grantUriPermission` mechanisms. Because the SAF result grant is temporary
and no persistable flag is requested, Kotoha drops its own handle rather than
causing cross-package revocation. The OS controls the grant's remaining lifetime;
this implementation does not claim immediate platform-level revocation. A
rejected `content:` result is not retained or read. Synthetic instrumentation
verifies that release/reselection stop further plugin reads and that no global
revoke call is made; it does not exercise live DocumentsUI/provider grant
behavior. Source: Android 15
[`Context.java`](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-15.0.0_r1/core/java/android/content/Context.java#6830).

It reads the
package-root `model_manifest.json`, then only terms files declared in the
manifest and bound to `files` rows with role `terms`. The directory pick uses
the shared 16-bit `SharedActivityRequestCodes` pool with text import, so picks
never collide; detached selections leave late-result tombstones.

`ModelTermsImport` rejects duplicate decoded JSON member names in any
manifest object, including alternate escaped spellings of the same name
(for example, `"id"` and `"\u0069d"`).

`ModelTermsImport` strictly validates the full `model_manifest.schema.json`
structure used here: required top-level keys with no extras, `id`/`engine_id`/
`adapter_id`/capability/`terms.id` patterns, executor/tasks/resources shapes
including the `storage_bytes` total, and exact complete terms coverage with
unique term IDs, and unique covered paths per entry. Multiple term records may
refer to the same terms file; each unique terms-role file must be represented by
a review record. Safe relative paths, exact byte lengths and SHA-256 values, and
strict UTF-8 are required before rendering. Every declared terms file is verified
once before the reviewer runs; unreferenced terms-role files fail closed. Package
ID, publisher, and every manifest-declared language route are shown as unverified
manifest claims.

Bounds are 1 MiB for the manifest, 1 MiB per terms file, and 4 MiB total
unique terms bytes (configurable in `ModelTermsImport`). Native reads enforce
the supplied per-file bound, consuming at most one sentinel byte to detect an
over-limit stream; the protocol ceiling is 4 MiB. Terms review itself opens no
weight file, and accepting terms enables nothing.

After acceptance, the user can separately and explicitly choose **Verify model
files**. A distinct session-only dialog explains that declared non-terms files
will be streamed and hashed in place. The user is asked for a fresh temporary
(read-only, non-persistable) directory selection for that one check; no URI is
kept past the operation. `ModelFileIntegrityPolicy` supplies the resource policy
to both Dart and the native boundary. `lib/editor_config.dart` exposes the
build-time deployment inputs `KOTOHA_MODEL_VERIFY_MAX_FILES`,
`KOTOHA_MODEL_VERIFY_MAX_FILE_BYTES` and `KOTOHA_MODEL_VERIFY_MAX_TOTAL_BYTES`;
the defaults remain 64 files, 2 GiB per file and 4 GiB total. A missing value
uses its documented default, while malformed, non-positive or unrepresentable
numeric values fail closed. File count must fit signed 32-bit and byte counts
signed 64-bit. These are build configuration, not a runtime preference or
claim about device capacity. The 8 KiB buffer
and one sentinel byte after the declared length are mechanism details, not
policy; the 4 MiB SAF metadata-read ceiling is a separate protocol bound. The
native plugin validates each declared path, positive length and lowercase
SHA-256, then streams the file. Only a boolean reply crosses back to Dart: no
weight bytes are copied into Dart, stored, cached, bundled, downloaded, or
handed to an engine. A hash matching the manifest is not proof of origin,
authenticity, or licensing, and this check adds no runtime, platform-support,
quality, or adoption claim.

Consent is session-only: acceptance returns an in-memory
`EphemeralModelAuthorization` held in volatile widget state, cleared on a new,
declined, or failed review and on disposal, and never persisted. It carries the
reviewed manifest id, the SHA-256 manifest and terms digests, the read-only
manifest-declared non-terms file metadata in manifest order, and a read-only
snapshot of the manifest-DECLARED capabilities. The reviewed id, not a separate
caller-supplied id, is the identity every consent query must match. That
capability snapshot is declaration-only: never verified
support, availability, licensing or runtime authorization; it exists so
declaration-level eligibility queries can be made without re-reading the package.
The temporary directory grant is released after review; that does not clear the
binding for this app session. A successful
“Verify model files” check also installs and activates that digest binding in a
volatile in-memory `ModelRegistry`; no bytes are copied or persisted and no
engine or runtime is enabled. A new review, consent withdrawal while the binding
is unreferenced, or disposal forgets the in-memory binding; a referenced binding
keeps its session consent and reports why. Any failed integrity recheck — a
cancelled or unconfirmed selection, an exception, a hash mismatch, or a failed
`release()` after a match — forgets an unreferenced binding, reports the integrity
failure, and keeps session terms acceptance; a referenced binding stays active
with its session consent and reports `modelBindingFailed` (the in-memory digest
binding could not be recorded). Neither binding is runtime authorization.

The review UI presents every verified document with its full text, usage
requirements, and required attributions, plus the unique verified terms-file
count, a runtime-disabled notice, and an integrity-only notice. When the manifest
declares capabilities, it also shows a "Declared capabilities (unverified)" section
with one "Declared route (unverified): <source> -> <target>" line per declared route
and an explicit disclaimer that declared capabilities are manifest claims only, not
verified support, availability, quality or runtime authorization. Hashes prove only that
the bytes read match the manifest; they do not prove origin, authenticity,
signature/provenance, or license approval. The engine remains disabled.

Model-status feedback uses fixed localized text only: package-supplied names, paths, digests, exceptions and caller text are never echoed. It is owned by the screen with a generation, so a newer status replaces the older one and an earlier status's expiry cannot clear it. Starting or cancelling a review, or invalidating an unreferenced binding, retires the stale model status; withdrawal and binding refusals still report their fixed text. Unrelated workspace notices remain in the `ScaffoldMessenger` queue: retiring model feedback never calls `clearSnackBars()`, so a queued ordinary notice survives.

Native verification uses `MessageDigest.getInstance("SHA-256")`. Native reads
and streaming hashes share the plugin's single busy slot: release, detach,
reselect, and a missing selection stop the operation, close the stream, and
reply with an error (`released`, `detached`, `busy`, or `cancelled`); mismatches
reply false. There is no retry, cache, or persisted result.

SHA-256 uses Dart `crypto` 3.0.8 (direct dependency). Pub archive
`sha256:e3626ae6270383c9e3a549f34c9e4cd26c09ae6a9adaab2bf4737a00340efdc4`
from `pubspec.lock`; upstream `LICENSE` at
`dart-lang/core/crypto-v3.0.8/pkgs/crypto/LICENSE` has
`SHA-256:ad6a71997da90924b2cfb1fb47ec46537f70faf469efe016168794ae45ed6888`
with BSD-3-Clause terms (permissive). Flutter 3.47.9's [license registry](https://github.com/flutter/flutter/blob/3.47.9/packages/flutter/lib/src/foundation/licenses.dart)
collects root package `LICENSE` files into `NOTICES.Z`, and
[ServicesBinding](https://github.com/flutter/flutter/blob/3.47.9/packages/flutter/lib/src/services/binding.dart)
registers a collector that exposes the generated file through
`LicenseRegistry`/`showLicensePage`. Kotoha keeps the separate custom Unicode
Bidi Data notice; it does not duplicate `crypto` in a manual asset. The local
generated unit-test bundle contains the crypto package notice, but the exact
retained distribution artifact's generated notice list remains uninspected.

Instrumentation uses synthetic package providers only; it does not exercise
live DocumentsUI/provider grant behavior. The only path that opens a declared
weight file is the explicit integrity check above: it streams bytes in place
and returns only a status, never the bytes or a stored artifact.

The in-memory `AcquisitionBroker` is a separate authorization decision, not a
transfer path. It requires the requested capability to be declared in the
exact accepted manifest snapshot, alongside the matching model/manifest/terms
binding, declared-file subset, configured destination, active purpose-scoped
consent and live request window. An undeclared capability is refused even if a
receipt names it. A permission is volatile and does not open files, transfer
data, call an engine, or enable runtime use.
