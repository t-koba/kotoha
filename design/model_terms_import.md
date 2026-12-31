# Android model-package review, integrity and storage

## Package and deployment trust

A package root contains `model_manifest.json` and `model_manifest.sig`. The
sidecar is a detached Ed25519 signature: exactly 64 raw bytes, not hex, Base64,
or JSON. Sign the complete manifest file as stored, including its UTF-8 bytes,
whitespace, and any trailing newline. Do not list the sidecar in `files`; its
root name is reserved, including case variants.

Set the compile-time `--dart-define=KOTOHA_MODEL_MANIFEST_TRUSTED_KEYS_JSON=…`
to a JSON array in this format (replace the placeholder with the actual key):

```json
[{"publisher":"Publisher name","public_key_hex":"<64 lowercase hex>"}]
```

Each row has exactly these two members: a nonempty, case-sensitive publisher
identity and a 32-byte Ed25519 public key. A public key may occur only once,
even if both rows assign it to the same publisher. Distinct keys can name the
same publisher. No key or key ID from the package selects trust. The default
is `[]`; an empty or malformed configuration rejects review before any package
file read. Deployments supply public keys, not signing seeds, secrets, or
model bytes.

Kotoha owns a copy of the raw manifest bytes before reading the sidecar with a
64-byte bound. It rejects absent, short, long, and over-limit sidecars. It tries
the configured keys on those exact bytes before decoding; exactly one must
verify. After strict UTF-8 and manifest validation, the signed `publisher`
claim must exactly match the identity configured for that key. Invalid trust,
missing or invalid signatures, verifier failures, and publisher mismatches do
not open the reviewer or read terms. Verification establishes which
**deployment-trusted key** signed the manifest, not the signer's legal
identity, license approval, use or redistribution rights, runtime readiness,
platform support, or quality. Model IDs, resources, capabilities, and language
routes are still manifest declarations.

## Pinned user-local PLaMo import

The separate **Import PLaMo from a local folder** action does not use the
publisher-key configuration and does not accept arbitrary unsigned manifests.
It selects the extracted PLaMo 3 Translate 0.8B Q4_K_M distribution and pins
these exact files:

| Package-relative path | Size | SHA-256 |
| --- | ---: | --- |
| `plamo-3-translate-0.8b-Q4_K_M.gguf` | 573126848 | `70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6` |
| `LICENSE/en` | 14585 | `0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7` |
| `LICENSE/ja` | 15669 | `835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a` |

Before opening the folder picker, Kotoha asks for explicit consent to read
and hash the model file. The dialog explains the manifest and terms reads,
in-place SHA-256 hashing, no app copy or storage, provider-managed staging, and
that this check does not authorize translation. Declining preserves any
existing session binding and performs no folder selection or package reads.
After confirmation, Kotoha reads the two bounded license files from the
selected SAF tree, streams and hashes the large model file natively, then
presents both exact license texts and the per-file digests for explicit terms
acceptance. The selected model bytes never enter Dart. Acceptance binds the
generated package manifest, model digest, and terms digest in volatile state.
The persisted record is explicitly `user_local`, has no signature, and never
fabricates a per-import attestation. Its publisher field is only the
model's claim, not authenticated identity. Copy and stored review recheck the
exact local declaration and terms through the shared package store; no
catalogue, network transfer, model bundling, or general unsigned-package path
is added.
Kotoha presents its personal-use restriction at selection and review. This
is not a legal determination, and import does not enable translation. The
separate translation permission covers source text and glossary entries with
renderings for the direction. Each chunk, including a split retry, includes
only terms found in that chunk by literal substring search after lowercasing
both strings. Terms spanning a boundary are not supplied across it.

## Review and in-place integrity

Kotoha requests only read access in the SAF directory picker and requires a
readable tree. [Android 15 DocumentsUI](https://android.googlesource.com/platform/packages/apps/DocumentsUI/+/android-15.0.0_r1/src/com/android/documentsui/picker/ActionHandler.java)
also returns write, prefix and persistable flags for tree selections. Kotoha
only queries the tree and opens input streams; it never writes to the folder.
Opening or streaming selected documents may cause the OS or provider to download
or stage content outside Kotoha. Kotoha cannot observe or control provider-managed
transfers; SAF selection alone does not guarantee offline access. Kotoha never
requests or takes persistable permissions. Release, reselection, or detach drops
the volatile tree handle; the OS controls grant expiry.
Kotoha does not call the global revoke API, which can remove another app's
matching grant. Picks share the 16-bit request-code pool with text import;
detached requests keep late-result tombstones. The [API 35 emulator check](distribution_evidence.md)
exercises DocumentsUI with a staged local folder and starting-location hint;
it does not cover arbitrary providers.

The importer rejects duplicate decoded member names (including escaped
spellings) and validates the full manifest structure, including scoped safe
paths (printable ASCII only, at most 1024 bytes total, 255 bytes per
slash-separated component, and 32 components), case collisions, exact byte
counts and storage totals, unique terms IDs, and complete terms coverage. Paths exceeding any
bound are rejected before traversal or storage. It reads each declared terms file once, checks its
exact length and SHA-256, and decodes it as strict UTF-8 before presenting full
text, usage requirements, attributions, and the verified file count. The review
also shows the manifest-declared capabilities and language routes as unverified
manifest claims, with an explicit note that they are not verified support,
availability, quality, or runtime authorization. Multiple
terms records can refer to the same file; unreferenced terms files fail.
Both initial and offline reviews retain each record’s validated `covered_files`
separately. The file list opens on demand and shows quoted package-relative
paths in manifest order, not a verification of license scope or file contents.
Manifest and terms reads default to 1 MiB each, with 4 MiB total unique terms
bytes. The native metadata-read ceiling is 4 MiB; reads consume at most one
sentinel byte beyond the supplied bound to detect an oversized file.

Explicit acceptance holds only an in-memory `EphemeralModelAuthorization`
with the model ID, the digests of the exact manifest and signature bytes,
the terms digest, and immutable file and capability declarations. The file
snapshot includes terms and retains a separate non-terms view for in-place
verification. Review does not open non-terms files. Declining or failing review, starting a new review, or disposal
clears an unreferenced binding. Review releases the temporary tree handle;
acceptance is for this session only and does not authorize runtime use.

**Verify model files** is separate: after explicit confirmation, a fresh
folder selection first re-verifies the package declaration and terms,
which must match the exact accepted session identity. A changed or invalid
package fails before model-file verification. Only then are the declared
non-terms files streamed in place and checked for their exact lengths and
SHA-256. The build-time settings
`KOTOHA_MODEL_VERIFY_MAX_FILES`, `KOTOHA_MODEL_VERIFY_MAX_FILE_BYTES`, and
`KOTOHA_MODEL_VERIFY_MAX_TOTAL_BYTES` default to 64 files, 2 GiB per file, and
4 GiB total. Invalid overrides fail closed. Count fits signed 32-bit and sizes
signed 64-bit. These limits are not measures of device capacity. Native
streaming uses an 8 KiB buffer and one sentinel byte, returning only a status.
Metadata reads, verification and storage share one native busy slot. During
model hashing and private copying the initiating button offers cancellation.
Release or detach requests cancellation without waiting on provider I/O.
The slot stays busy until the worker and any asynchronous stream close
finish; a blocked provider can delay reuse. Once the worker claims commit,
cancellation cannot roll it back and the operation reports its own result.
The in-place check does not make a copy.

An external check alone never activates a package. Failed or canceled
checks, including failure to release after a match, forget an unreferenced
binding and withdraw runtime permission but keep session terms acceptance.
A referenced binding retains session consent, and the binding
failure is reported instead. Model status uses fixed localized messages with no
package paths, exception details, or digests. The separate `AcquisitionBroker`
checks the exact accepted digest binding, declared capability and file subset,
configured destination, active purpose-scoped consent bound to that destination
as its party, and live request window;
it does not transfer data, open files, or enable an engine.

## App-private copies

After session acceptance, **Copy model package** asks for separate copy
consent. Declining does not open a picker or request a copy. On confirmation,
Kotoha asks for a fresh temporary SAF selection and silently rechecks the
package declaration and terms. The manifest, terms, provenance, signature
where applicable, and model ID must match the accepted session binding.
Only after successful storage and release of the temporary tree handle can
this action activate the copy in the volatile `ModelRegistry`.

Android streams the manifest, any sidecar and all declared files (including
terms) into its app-private, no-backup directory. It checks the digests and
declared lengths during copying and publishes the copy only after successful
verification. The same configured file limits apply to all declared files
for the copy; the manifest and sidecar have their own metadata bounds. Only
bounded review metadata enters Dart. The opt-in Android evidence consumer
uses the Kotoha `kotoha_*` runtime through a debug-only Kotlin/JNI bridge. The
Dart caller checks its volatile per-job runtime grant, requires it to be bound
to the translation purpose, `translation.text` capability and local consumer
party `kotoha.local`, and supplies the explicit 64-character lowercase
SHA-256-shaped `input_snapshot` from storage `segment_snapshots.snapshot_id`; the prototype does not integrate storage, so
the caller supplies that identifier. The bridge registers cancellation on the
platform thread. Its worker validates segment and stop data before model
access and matches committed events against the same parsed segments.
The bridge opens the accepted app-private
package under a lease, rechecks its manifest/terms/model identity, and registers
a process-private broker reference to the read-only weights descriptor. A
lease pins the file and checks its length; it does not certify its contents.
Before parsing or loading the weights, the native worker checks the exact
size and hashes that descriptor once per batch against the manifest SHA-256.
It runs a bounded text job, carries the snapshot identifier unchanged into the committed event,
and exposes committed/terminal events through polling; missing, malformed or
mismatched snapshot identifiers are rejected. The bridge drains the terminal
event and releases native handles, the broker reference, and the package lease
in dependency order. If drain, destruction or lease close fails, the bridge
retains the unresolved handles and lease across Flutter engine detach and
refuses further inference. This failure overrides cancellation. The session
keeps its registry pin and blocks model controls, including fresh permission;
the store refuses offline review and deletion of leased packages. Because
retrying destruction of an uncertain handle is unsafe, recovery requires
ending the app process, not just recreating the activity. Save or copy any
unsaved work first. Ordinary failures with confirmed cleanup release the pin.

The local PLaMo declaration supplies storage sizes but no memory estimates.
Review reports unknown peaks, not the declaration’s zero placeholders. After
weight verification, the Android worker checks the system’s
[`MemoryInfo.lowMemory`](https://developer.android.com/reference/android/app/ActivityManager.MemoryInfo#lowMemory)
signal before submitting each batch. It refuses a new load under reported
pressure, releases the lease and lets the user retry. This snapshot is neither
a memory reservation nor a prediction that the model fits.

The current pinned llama.cpp backend cannot
enforce a hard memory bound, so the debug adapter passes the explicit unbounded
`memory_budget_bytes = 0`; `kotoha_runtime_create` rejects any nonzero budget
with `KOTOHA_UNSUPPORTED_CONTRACT` before allocating a runtime or accepting
engine/job/model work.
The native API receives no consent receipt, consumer-party binding, or
runtime-grant token, so it does not independently enforce the Dart grant. The
library is included only in the dedicated evidence/debug build (native CMake
option off by default) and excluded from ordinary, profile, and release builds.
The [Android route audit](translation_route_audit.md) covers real-weight
emulator inference and its limits. No production direction is enabled.

**Stored model packages** lists copies from Android storage by model ID,
with digest-keyset pages from an app-private SQLite index that contains only
package identity and review metadata, never model bytes. The current index is initialized only for a new, empty store and is updated
with a durable one-operation journal beside the package directories; an
interrupted rename/index update is reconciled before the next storage read.
Older app-private index and metadata formats are not read by the app.
Operations must rewrite existing stores to the current form before an update;
otherwise the app refuses them without changing their bytes and reports that
recovery is needed. External model manifests and terms continue to use their
current package contracts; their versions are not an internal store
compatibility path.
**Review terms offline** checks the stored manifest, listed identity and
terms without SAF. Signed packages require a valid signature under current
trust; local PLaMo requires the exact pinned declaration and licenses.
Declining leaves the current session unchanged. Explicit acceptance can
replace an unleased binding and activates the stored copy, without restoring
any prior runtime permission. The workspace asks for translation consent only
for an active package with a prompt policy matching its provenance and manifest
digest for at least one declared direction. Each translation requires its own
exact direction in that policy. The panel and confirmation show configured
source → target codes, not every direction listed in the terms review.
Without a matching direction the panel reports translation unavailable. The runtime
still checks the private weight under lease before loading it. If the runtime
cannot open or verify the copy, the card stays unchanged. For repeated
failures, keep the original folder, clear session consent to deactivate the
model, delete the private copy and copy the package again.
A confirmed
**Delete copy** removes only the app-private copy, not the original folder.
The volatile registry refuses deletion of an active or leased digest. Copies
outlast session acceptance; no consent is persisted by storage, review or
deletion.

## Verification library and notices

Dart uses `sodium` **4.0.3** via `SodiumInit.init()` and
`crypto.sign.verifyDetached`. Its native build hook uses the supplied
libsodium 1.0.21 stable source archive; no `sodium_libs` package is used. SHA-256
uses Dart `crypto` 3.0.8 and Android `MessageDigest` for in-place streaming
and copying.
The Android local runtime builds against `ggml-org/llama.cpp@22d68b8ac3be9f81121b52268de6a8d094dacc07`
from the SHA-pinned archive in `tools/engine_probe/fixtures.json`. Its exact
upstream top-level MIT license (`94f29bbed6a22c35b992c5c6ebf0e7c92f13b836b90f36f461c9cf2f0f1d010d`)
is available in the user-visible license page. This is not a complete notice
or redistribution review for selected native members. Local Flutter tests are
not Android or Apple build, distribution, or runtime readiness evidence; the
current Android checks do not establish Apple builds, release bundles,
distribution, or runtime readiness beyond the tested emulator configuration.

The following are the selected terms for the added resolved packages under
[`dependency_policy.json`](specs/dependency_policy.json). Each selected term
is permissive. The source is the `LICENSE` in each versioned Pub package;
`pubspec.lock` pins the Pub archive digests. The sodium package's two notice
sections apply together (BSD-3-Clause **AND** ISC) but do not describe
all files in the nested native source archive.

| Source/version | Selected terms | Scope | `LICENSE` SHA-256 |
| --- | --- | --- | --- |
| `sodium` 4.0.3 | BSD-3-Clause AND ISC | Dart bindings and native root terms | `ac7e270595b522be76dc764fee6370fe0506a85fe06319be002d32b19482001d` |
| `archive` 4.7.1 | MIT | Native build-hook extraction | `32f97d332eae7453ec4079858e6f1d74be85beeb6d3881068b47d02a379cccea` |
| `csslib` 1.0.2 | BSD-3-Clause | Transitive web updater tooling | `dfb09c74e29386cd3e2719f32d4995d59526179753931d31840757c77fbf2791` |
| `freezed_annotation` 3.1.0 | MIT | Dart binding annotations and helpers | `757d9c09a9a2a701144328c0fd596234ea287ff62952b39cd22f9ad4caed1171` |
| `html` 0.15.7 | MIT | Web updater tooling | `6ed8a26ed0f30589422f86356eed53bb6dacffc3e2fd4feddc944c4331945151` |
| `json_annotation` 4.12.0 | BSD-3-Clause | Dart binding annotation dependency | `143839f62c9b7f88143ea9f688361c27050888acde7696b34e04414bd254fafc` |
| `posix` 6.5.4 | MIT | Native tooling and binding dependency | `aaf6271abd048deb3125828613f1797b7556472de6c7acd7103bd43e9cb6a84b` |

Keep the binding copyright, conditions and disclaimer with source and in
binary distribution materials; do not imply endorsement. Keep Frank Denis’s
ISC copyright and permission in all copies. In addition to these generated
notices, the license page supplies `libsodium 1.0.21 native sources`:
Percival and Peslyak BSD terms for SHA-2, PBKDF2 and scrypt (including the
separate unconditional grant), Bernstein public-domain statements, BLAKE2
and Argon2 dedications with CC0 1.0, and Windows resource attribution.
These cover candidate inputs even when verification calls only a subset of
the API. See [native evidence and remaining checks](distribution_evidence.md#libsodium-native-sources)
for file scope, branch selection and redistribution requirements.

`archive` 4.7.1 also publishes `LICENSE-other.md` at tag `v4.7.1`, commit
`e97951d48d2d19309be87b17d4ef4d2d74994d7d`; the complete source file has
SHA-256 `b8861b258b8eedd1605f5203b0f51e8022c5c156cb97da1c465e4e355672738b`.
It names derived-code notices for zlib.js, JZLib, bzip2, zlib-ng CRC32, and
Zstandard/xxhash. Flutter's generated `NOTICES.Z` contains the package's
primary `LICENSE` section, but not this additional file. The app therefore
bundles a full text copy (line endings normalized) as `archive 4.7.1 additional
upstream notices` in the user-visible license page and verifies its normalized
hash in `test/licenses_test.dart`. The tag-pinned text is not a byte-for-byte
join to the Pub archive, and this does not establish which derived components
are selected or redistributed. The native hook outputs a libsodium code
asset, not the Dart extraction tool;
web updater tooling and its test fixtures are not part of the native import
path.

Flutter collects root package license sections into `NOTICES.Z` and makes
them user-accessible through `LicenseRegistry` and the license page.
`test/licenses_test.dart` hashes the complete normalized generated notices for
`sodium`, `libsodium`, `archive`, `csslib`, `freezed_annotation`, `html`,
`json_annotation`, and `posix`, in addition to the custom Unicode data (bidi and llama.cpp)
notice. These package-level texts do not close source-to-member selection,
complete redistribution, or legal-clearance questions; platform readiness
remains unestablished.
