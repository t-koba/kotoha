# SQLCipher candidate dependency audit

**Workspace storage decision (2026-11-18): OS-provided crypto with a protected
data key, Windows first — selected for implementation, not yet for release.**
Durable save/reopen is a product goal. The operator asked Kotoha to choose the
backend under [dependency_policy.json](specs/dependency_policy.json) and to produce
the required evidence with the project's own tooling, tests and CI, rather than by
manual vendor-archive or platform attestation. The selected direction is a native
encrypted-file adapter: a versioned, authenticated draft envelope encrypted with an
OS-provided AEAD (Windows CNG AES-GCM first), whose random data key is held by the
existing Windows user-scope DPAPI `ProtectedKeyStore`. Kotoha owns the file protocol
and key lifecycle, not the cipher primitive. The vendor-prebuilt SQLCipher binaries
audited below remain **unselected**: their source-to-binary provenance and notice
closure cannot be established from the published artifacts. `DraftStore` serializes
`TextWorkspaceDraft` as JSON inside the encrypted envelope. Development builds
call it on explicit Save workspace and restore the saved draft at startup where
a supported store is selected and available; unsaved edits remain in memory
only, and saving fails closed where no store is available. Explicit
selected-text export is separate. Draft-key generation is available only
through explicit initialization (including a first Windows save), not through opening or loading a key store or
launching the app. Windows uses `initializeWindowsDraftKey`; iOS and macOS now have
a source-level Keychain adapter in `lib/apple_protected_key_store.dart` and
`apple/DraftKeychainPlugin.swift`, with a non-synchronizable item and a
`WhenUnlockedThisDeviceOnly` default configured by `KotohaProtectedKeyAccessibility`
in each `Info.plist`; the only alternate allowlisted value is
`afterFirstUnlockThisDeviceOnly` for an explicitly required background-access
policy, and accessibility changes apply only to new items. macOS explicitly selects
the Data Protection Keychain. Apple TN3137 says its macOS access groups derive
from code-signing entitlements and require authorization by a provisioning profile
(receipt `25235369899c96a9e0e923aa7a2c906c3593c3d9be0399b4fe6c322e09f6ec75`);
TN3125 identifies `keychain-access-groups` as a restricted, profile-authorized
entitlement (receipt `2118f2623759c1efce1af1e914017801d9e8eee3bcb321a6b4729364490e25f9`).
No distribution signing identity or profile exists in this environment. The
Apple Keychain adapter is wired into `DraftStore` selection, app startup and
the workspace UI in development builds, but Keychain item creation under
distribution signing, successful macOS Keychain operations in a signed build,
and physical-device behavior remain unverified. Android likewise has a
protected-key provider wired into the same startup selection in development
builds, emulator-proven but not physical-device-proven. Current receipt-bound
native evidence and the remaining storage (distribution) gate are summarized
under [Completion gate](#completion-gate).

## Selected storage direction

Three paths were compared against the policy's evidence rules and the requirement
that evidence come from the project's own tooling, tests and CI:

- **Vendor-prebuilt SQLCipher** (audited below): rejected for this slice. The pinned
  source archives and commits are mutable and unsigned, the build workflow does not
  verify their bytes, the attestation BOM is schema-invalid, and the SLSA predicates
  do not bind the SQLCipher/OpenSSL sources. Project tooling can rehash and inspect
  the binaries but cannot recover the missing source-to-binary and notice closure.
- **Hand-built Dart AEAD on `crypto` 3.0.8**: rejected. `crypto` supplies hashes,
  HMAC and PBKDF2 but no AES; a password KDF is unnecessary for a random data key,
  and a new HMAC-CTR/AES construction would make Kotoha the owner of the primitive
  and its nonce, side-channel and failure behavior — a burden standard KAT vectors
  do not discharge. It also leaves the native key-store gap on other targets.
- **OS-provided crypto and key protection** (selected): Windows CNG AES-GCM for the
  draft envelope, the existing user-scope DPAPI `ProtectedKeyStore` for its data key.
  The primitive is platform-provided, so its license/provenance evidence is a scoped
  `platform_runtime_review` entry, not a bundled-dependency closure. CI can observe
  the provider actually used after the crypto calls, verify the OS library is not
  redistributed, and hold the adapters to reviewed terms. The Apple Keychain and
  Android Keystore providers protect only the draft data key; neither implements
  draft-content AEAD or workspace persistence, recovery, or backup/restore.

**Android protected-key provider.** `openAndroidProtectedKeyStore` makes no
channel calls, generates no key, and writes no files. The Android handler for
`org.kotoha/protected_key` wraps only explicitly supplied bytes with a private
AES-256 key in `AndroidKeyStore`. It checks and reads the stable alias before
any generation, under a process-wide lock shared by all engines in the default
app process. A reported lookup failure or incompatible entry is not absence;
unwrap never generates, and the provider never replaces or deletes an alias.
The lock matters because the AOSP AES generator at revision
`aa8b0d74f4f4e14c3591582bad7baead0d30e655` can replace an existing entry.

The existing `KKEY` v1 envelope contains an Android v1 frame: a version byte
and one-byte plaintext length (1–255), authenticated as associated data, then
a provider-generated 12-byte nonce, ciphertext and a 128-bit GCM tag. The
plugin stores it in the private app data directory. It exclusively creates a
pending marker and the destination, flushes file and directory, and publishes
by removing the marker. Readers reject a pending write even when the file looks
complete; missing storage, invalid frames and I/O failures are not absence.
An interrupted write can leave the marker and file in place; there is no reset
or recovery path. This is not a power-loss durability or hardware-backing claim.

Dart tests exercise the channel contract with synthetic bytes. Native evidence
is limited to the [API-35 emulator checkpoint](#completion-gate). The provider
was not yet connected to app startup, `DraftStore` or the workspace UI at that
checkpoint and changed neither backup policy nor user-facing persistence or
platform support then (now wired in development builds; see
[Completion gate](#completion-gate)).

Selection was for implementation only at that checkpoint. Production user writes
remained disabled until the completion gate passed (current development-build
policy: see [Completion gate](#completion-gate)); exact round-trip and edit integrity, a fresh nonce per
save, authenticated format metadata, tamper/truncation and missing-key failure
behavior, key lifecycle and recovery, encrypted backup/restore, and supported-platform
behavior.

`lib/windows_draft_aead.dart` implements the envelope codec's AEAD and nonce
interfaces using the OS `bcrypt.dll`: AES-256-GCM with a 32-byte key, a 12-byte
nonce from the system-preferred CNG RNG, and a 16-byte tag. Only CNG's exact
authentication-tag-mismatch status means authentication failed; other errors stop
the operation. The provider does not mutate caller buffers. It clears its own
native byte copies on a best-effort basis, not the Dart heap or CNG internals.
The Windows CI job has a bounded synthetic in-memory envelope test; only a
passing result on the exact tested revision is native-behavior evidence. The provider does not perform file I/O. The FFI contract is referenced to Microsoft
Learn's [BCryptGenerateSymmetricKey](https://learn.microsoft.com/en-us/windows/win32/api/bcrypt/nf-bcrypt-bcryptgeneratesymmetrickey)
(receipt `2dfac394f055dc65eaf96fd9d6982134a3aae1cc178d59de3aff5b6c4027ea60`,
SHA-256 `53bae3b5a9c6653586e1bbe6c1c78b0850f8ae04c6b6995cf36951d27f4655a6`),
[BCryptOpenAlgorithmProvider](https://learn.microsoft.com/en-us/windows/win32/api/bcrypt/nf-bcrypt-bcryptopenalgorithmprovider)
(receipt `c891f5a37fdbd53feecbd76f40c4dd90a4a47a3421938a417c0cc6809976ea07`,
SHA-256 `5685ce78fd2c2ea2a3cc566b4c7fddcfe63473540b7125b7be9638b8a712c122`),
[BCryptEncrypt](https://learn.microsoft.com/en-us/windows/win32/api/bcrypt/nf-bcrypt-bcryptencrypt)
(receipt `fc81cb831dd8c19402e180e854c40fd131a3a982c07685d3e15129275920d827`,
SHA-256 `d7293c2409a4227e3fb8efd929e2d09c8c0fd8f79fd01697eb86c28665add873`),
[BCryptDecrypt](https://learn.microsoft.com/en-us/windows/win32/api/bcrypt/nf-bcrypt-bcryptdecrypt)
(receipt `e7e671e86e14e9ba9da7b510bf376d20bbf0e39afe7dd648118e8fb0f280e5fa`,
SHA-256 `dc418e35933e28b3c84ff4e696fd3a55bf441fba15164c991af8bd9684b5ade2`),
[BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO](https://learn.microsoft.com/en-us/windows/win32/api/bcrypt/ns-bcrypt-bcrypt_authenticated_cipher_mode_info)
(receipt `86f96a19dafeeb0ace9ce5603babbfea440a47d330cd218088234bf2e4ec05da`,
SHA-256 `7545eb2a35f9da383cde873ef4a646d980fbe50b78e0be2db0345124e95eb79d`),
and [BCryptGenRandom](https://learn.microsoft.com/en-us/windows/win32/api/bcrypt/nf-bcrypt-bcryptgenrandom)
(receipt `7f40f98727b689ce18f245970e9a46269a81bc92cb5c28f4ea668568041653db`,
SHA-256 `463e775dbf5107abd7453a9e620af323eb2a04a5511b39d5f8bfe3880c9ec4ff`).
These API references do not establish runtime or distribution support.

`initializeDraftKey` requires the paired `DraftFileStore`. Only if the key is
absent does it check the draft: committed bytes (even empty) block generation
with `draftExists`; pending-only or unreadable storage propagates the file
failure. None of these cases writes either store. This preflight is not atomic:
integration must synchronize initialization through protected readback with all
draft writers and restores across processes. After reported create success,
the initializer loads once through the protected store and compares all 32 bytes
with a private snapshot taken before publication. Absence or mismatch fails with
`KeyStoreFailure.create`; read, format and unprotect failures propagate. No
failure triggers a rewrite or deletion. Temporary initializer buffers are cleared
best effort, not guaranteed erased from managed memory. This check establishes
neither crash durability nor a valid key/draft pair.

`DraftStore.load` returns null for confirmed absence or a decoded draft with its
revision: SHA-256 (hex) of the exact authenticated encrypted envelope, with no
additional stored metadata. `save` requires `expectedRevision`: null for creation,
otherwise the revision the edit was based on. Read, authentication and decoding
errors take precedence over comparison. Before accepting a draft, the store
rejects repeated JSON member names within each object, including translation
entries and names equivalent after unescaping. UTF-8, JSON and schema failures on
authenticated plaintext surface as a fixed `FormatException` without source
bytes or text, including during save preflight, pending inspection and resume.
A mismatch raises `DraftConflict` before
writing; reload and reconcile rather than retrying the stale edit. Identical
bytes restored later are indistinguishable; this is not rollback protection.
Before writing, the store authenticates and decodes
the candidate and requires the exact JSON bytes captured at invocation. After a
reported commit, only byte-identical envelope readback returns the new revision.
`DraftReadbackFailure` (missing, mismatch or unreadable) means the previous draft
may already be replaced; there is no automatic retry, rollback or staging cleanup.
Callers must serialize the entire operation through readback across stores,
isolates and processes. This check does not reopen the protected key or establish
crash durability.

`WindowsDraftStore` (`lib/windows_draft_store.dart`) pairs the single logical
`draft` under `drafts` with the application support directory's DPAPI key.
Each load or save takes a nonblocking exclusive Windows byte lock on the first
byte range of `draft.lock` in that directory before key or draft preflight.
The empty file persists; ownership belongs to the handle, not a marker to
remove after interruption. Contention fails closed. The handle stays locked
through key publication and verification, draft authentication, commit and
readback as applicable, then unlocks and closes even on failure. Load never
creates a key. Save captures the draft at invocation. The operation borrows
its recovered key only until completion and clears the owned bytes best effort.

Only cooperating clients are serialized; direct lower-layer access and any
future restore must respect the same guard. The lock covers revision comparison
and publication, not the editing session. Only a save expecting absence can
initialize a key. If both files disappear, a stale update conflicts without
recreating either; a draft without its key still fails with `draftExists`.
Key and draft publication
are not a single transaction; interruption can leave a key without a draft or
pending files. No automatic recovery, backup or power-loss durability is implied.

`initializeWindowsDraftKey` (`lib/windows_protected_key_store.dart`) is the
lower-level initializer used by save. It loads the app-support `db-key.dpapi`
through the user-scope DPAPI `ProtectedKeyStore`. If key and draft are absent,
it generates a 32-byte AES-256 key with the CNG RNG used for envelope nonces.
Concurrent callers may generate candidates, but the store publishes at most one
key without replacing a destination. The initializer reuses the committed key on
reopen and rejects invalid framing, failed unprotect, or a key of any other
length. If it encounters pending creation, a conflict, or an uncertain create
result, it reloads once for a valid committed key. With none available, it fails
without retrying creation. An existing `.pending` file is not an empty store and
is never promoted or discarded by the initializer. Corruption or unreadable
storage never authorizes replacement. Neither the workspace UI nor app startup uses this path.

`lib/windows_draft_file_backend.dart` supplies the Windows-only opaque-byte
backend for `DraftFileStore`. It uses a `drafts` subdirectory of application
support (an injected temporary directory in tests). SHA-256 of the exact logical
name's UTF-16LE code units gives a fixed lowercase filename stem with separate
`.draft` and `.pending` suffixes. The digest avoids exposing raw names in paths;
it is not encryption and does not conceal guessable names. Only a missing leaf
means absence; access, sharing and missing storage-directory errors are failures.

Windows CI reported discard failure with OS code 0 before the first save.
The win32 6.4.0 binding reads thread-local last error separately from both
`CreateFileW` and `GetFileAttributesW`; the log does not establish why the
code was zero. An invalid handle with `ERROR_SUCCESS` proves nothing about
absence. Only discard without reviewed bytes can then succeed, and only if
a fresh read-only attribute check explicitly reports `ERROR_FILE_NOT_FOUND`.
An existing entry still fails. Attribute checks repeat once only for
`INVALID_FILE_ATTRIBUTES` with `ERROR_SUCCESS`; repeated ambiguity, directories
and reparse points fail closed. No open, byte read or mutation is retried.
These observations are not atomic.
Errors expose an operation and, when available, a numeric OS code, not a path.

The backend owns the full write/commit lifetime. A Win32 `CREATE_NEW` handle
with no sharing owns staging through `FlushFileBuffers` and the same-directory
`SetFileInformationByHandle(FileRenameInfo)` replacement. The rename targets the
open source, never another writer's staging. Discard needs delete access and is
refused while a writer holds that handle, regardless of isolate or process. A
failed replacement leaves prior committed bytes intact and staging pending;
loading never promotes or discards staging. This assumes inherited app-profile
ACLs and does not defend against same-user tampering, provide power-loss
durability, or implement automatic recovery or backup.

`WindowsDraftStore.inspectPending()` takes the same profile lock and uses only
an existing protected key. With a usable key it returns null for absent staging,
or authenticates and decodes staging even alongside a committed draft. Its
revision identifies the staged envelope, not a save precondition or proof of
freshness. Normal load still prefers committed data. Missing-key checks still
report `draftExists` for committed data or `savePending` for staging alone.
Inspection rejects live writers, directories and reparse points (the attribute
check and read assume cooperating profile users). It may create directories and
the lock file but never promotes, discards or repairs data. No UI invokes it.

`WindowsDraftStore.resumePending` is an explicit non-UI operation. Supply the
reviewed `pendingRevision` and an `expectedRevision` for committed data (null
requires absence). Under the same profile lock it uses only the existing key,
reauthenticates and decodes both entries when present, and checks both revisions.
It opens existing staging exclusively without following reparse points, rejects
unsafe attributes or any length/content difference, then flushes and renames
that handle. Precommit failures leave both entries alone. As for save, failed
readback means the outcome is uncertain: reload rather than retry blindly.
The lock serializes cooperating clients, not arbitrary filesystem changes;
review does not establish recency or prevent replay. This is not automatic
recovery, a backup or a power-loss guarantee.

To keep the committed draft, explicitly call `WindowsDraftStore.discardPending`
with its non-null `expectedRevision` from load and the reviewed `pendingRevision`
from inspection. If staging cannot be decoded, `pendingRevision()` returns its
SHA-256 identity even for an empty file (null for absence). This digest neither
authenticates data nor proves corruption. Confirm loss of those exact bytes;
never automatically retry with a refreshed digest. Under the profile lock and
with the existing key, discard authenticates and decodes the committed draft
and checks its revision. For an interrupted first save, explicitly passing
`expectedRevision: null` instead requires verified committed absence and allows
only zero-byte staging, never a nonempty sole copy. After clearing it, reload
before saving anew. Both paths check the reviewed staging digest and compare
the exact bytes again on the exclusive handle used for deletion. Windows
refuses directories, reparse points and multiply linked staging.
Success requires confirmed absence after close; on failure reload and inspect
again, since deletion may already have occurred. The same cooperation and
replay limits apply as for resume. No UI or last-copy discard is provided.

For nonempty staging alone (such as a partial first write), explicitly call
`WindowsDraftStore.preservePending(pendingRevision: reviewed)` with the raw
identity from `pendingRevision()`. Under the same lock with the existing key,
this requires committed absence and reviewed nonempty bytes. Windows compares
and flushes the same exclusive regular, single-link, non-reparse handle before
renaming it to `<stem>.<revision>.recovery` without replacement. A collision
leaves both files untouched. These are user-retained bytes, not temporary
files: no automatic cleanup, authentication or recoverability is implied.
Reload before saving anew. At that checkpoint this did not yet enable production
draft persistence (current development-build policy: see
[Completion gate](#completion-gate)).

Windows filesystem tests use synthetic data in isolated temporary directories.
See the [completion gate](#completion-gate) for revision-specific coverage.

**SQLCipher status: blocked; not approved for distribution or draft persistence.**
This is a static review of 17 vendor-prebuilt SQLCipher candidates pinned by
`sqlite3` 3.9.0, not a claim about shipped Kotoha binaries. The current
`pubspec.yaml` and lockfile contain no `sqlite3` dependency or SQLCipher hook
selection. No native library was executed, no target-platform behavior was tested,
and no user text was persisted. The host does not manually verify vendor archives
or attestations; the selected direction above is evidenced by project tooling and CI.
If Kotoha selects SQLCipher, its own pinned build workflow must verify inputs
and retain source-to-binary, component, and notice evidence. The governing rules are
[dependency_policy.json](specs/dependency_policy.json).

## Provider finding

Every candidate contains a NUL-terminated `4.20.0` string. All four Android,
five Linux and three Windows candidates contain `OpenSSL 4.1.0 23 Oct 2026`
and `sqlcipher_openssl_` implementation strings. All nine ELF candidates also
define `EVP_EncryptInit_ex` rather than importing it. None of these twelve
libraries names an external OpenSSL library in its inspected dependency table.
Together these are evidence that OpenSSL code is included, not merely supplied by
the OS. The Windows finding uses implementation/version strings and the PE import
table; it is not a reconstructed build manifest.

All five Apple candidates instead contain `_sqlcipher_cc_setup`,
`_CCCryptorCreate` and `_CCKeyDerivationPBKDF`, have system framework/library
load commands, and contain no `OpenSSL ` string. This supports CommonCrypto as
the platform-provided provider; absence of a string alone would not prove it.

The package's `doc/hook.md` says OpenSSL is linked on Android, Linux and Windows.
That agrees with these exact artifacts. A generic SQLCipher Community Android
matrix describing LibTomCrypt 1.18.2 does **not** identify the provider of these
sqlite3.dart binaries. Do not substitute that matrix's license closure for this
inventory. Static evidence settles this provider discrepancy, not the complete
build provenance or all embedded third-party code. The operator-approved LibTomCrypt
1.18.2 terms apply to the upstream Community Android package, not to this candidate;
they do not replace the OpenSSL review for these exact assets.

## Evidence and source identity

Candidate URLs are
`https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-3.9.0/<filename>`.
The filenames below are the exact release names, including `ios_sim` and `ia32`.
Every cached asset was rehashed and matched both its filename's entry in
`lib/src/hook/asset_hashes.dart` and the complete 17-entry SQLCipher set there.
A package pin is an integrity reference, not independent authentication of the
publisher or a source-to-binary reproducibility proof. The package's `doc/hook.md`
advertises SLSA level 3 attestations and CycloneDX SBOMs through GitHub
attestations. The [GitHub release API response](https://api.github.com/repos/simolus3/sqlite3.dart/releases/tags/sqlite3-3.9.0)
was fetched at `2026-11-29T07:38:50Z` with SHA-256
`3c9725c5e7ebdb6bcd57e68f5eda6d0f09f72e97f09133a3d84f7f76dc9b0c85`
(receipt `8c5eb3b206c0cf56fd0c98b1e7be135f8feac9dca65e6052a8b9c1019b5715d1`);
an earlier fetch had SHA-256
`059f48b2cad716889157567106ca3a89df6b45d05cf2b5e0ffb29f734ddb8423`. Both
observations report `immutable: true`, 53 assets including 17 SQLCipher
candidates, and the exact Android ARM64 asset digest
`e615e2750c5fa455d5a7e70fe4df86c3a2f5696367ceb021d46a9262120df046`.
Because the response includes mutable `download_count` values, its whole-body
digest is observation-specific; the immutable flag, asset inventory and asset
digests are the stable claims here.
The upstream `asset_hashes.dart` at [package commit
`28bd9b4cd33f02cff3ded6836459ba609a6016cc`](https://github.com/simolus3/sqlite3.dart/commit/28bd9b4cd33f02cff3ded6836459ba609a6016cc)
hashes to `f95b40332e3087c1a0f5c1a75729b511305903ee0e07e5ebfb70b6d4b22b37fc`,
the same digest as the cached file below. These are API/source-content claims;
the [GitHub commit API](https://api.github.com/repos/simolus3/sqlite3.dart/commits/sqlite3-3.9.0)
reports that package commit unsigned. Hash agreement alone establishes neither
source authenticity nor the release response.

The GitHub attestations API response for the target digest was fetched at
`2026-11-29T08:07:51Z` (receipt `9cef6af24c5371589862453763205a280ed8`, SHA-256
`49305cbfd181e56115a90e3e64c92f223600828d777ae6c0258fddc088cca582`, 195,525
bytes) and parsed in an isolated experiment; signatures and the trust chain
were not verified. Every bundle URL in that response carries a signed expiry,
and several releases share the same asset digest, so the whole-body digest and
statement counts are observation-specific. The observed response contained two
release statements, four SLSA provenance statements and four CycloneDX 1.7 BOM
statements. Every decoded, unverified subject set includes the exact Android
ARM64 hash. The decoded BOMs have the same component/version inventory: 17
SQLCipher binary assets and version-only SQLCipher 4.20.0 / OpenSSL 4.1.0
entries. Their declared SQLCipher/OpenSSL license expressions use a singular
`license` property. The official CycloneDX
1.7 schema requires component `type` and `name`, allows `licenses` (plural), and
rejects unknown properties, so these two BOM component entries do not satisfy
the schema. Do not use the fetched BOM as a valid license inventory.

The decoded SLSA predicates name the package source commit and
`compile_sqlite.yml` workflow, but list only the `sqlite3.dart` source commit as
a resolved dependency. They do not bind the SQLCipher/OpenSSL source archives
or build inputs.

The package downloads the SQLCipher v4.20.0 generated tag ZIP. GitHub's
[SQLCipher release API](https://api.github.com/repos/sqlcipher/sqlcipher/releases/tags/v4.20.0)
response (SHA-256 `461b6b7a5f99970f1267d297cd457f036fa3b203aead9830d706d65024c928f3`)
reports the release as mutable with no uploaded assets; the tag currently
resolves to unsigned commit `355d4db92d3404e71faa8088d071a71d767807f4` (commit
API response SHA-256
`9652931d4973fe6db271b166def0cdc906e5d8f3a3df79df0ecaafb5d9ea03af`). No
published digest for the generated ZIP was found.

The workflow downloads the OpenSSL 4.1.0 GitHub release asset at the exact URL
shown in `compile_sqlite.yml`. The latest observed [OpenSSL release API](https://api.github.com/repos/openssl/openssl/releases/tags/openssl-4.1.0)
response (SHA-256 `38e32da590820e0ec229a304d801b21c370ec5c8b9d8041046e1bac360575db7`)
reports the archive digest as `50c17baf54cb008f6ce42d50deb4b28050a1aad711636cabd4b241c7e90cc2fd`,
marks the release mutable, and lists an `openssl-4.1.0.tar.gz.asc` sidecar
(931 bytes; reported SHA-256
`d66bbf4cb7810c1c3dcab2aa29b824c9f3793cd28288e7aa698ef848c0e6db33`). The
pinned `compile_sqlite.yml` instead downloads the archive with `curl -L ... |
tar --extract --gzip`; the workflow has no `.asc`, `gpg` or `sha256sum` check,
so it does not consume the reported sidecar or verify the archive digest. Neither
sidecar contents nor signing-key trust was verified. The tag resolves to unsigned commit
`2f4e3a5fec05394068cfa7379890ab552483a8a6` (commit API response SHA-256
`d22a3269c15f93f8995e2b11ef62db02b013784e5359d0782774bdc39308cc2c`). All these
GitHub API claims remain external-untrusted.

The pinned [`download_sqlite.dart`](https://github.com/simolus3/sqlite3.dart/blob/28bd9b4cd33f02cff3ded6836459ba609a6016cc/tool/download_sqlite.dart)
uses `curl -L` and `unzip` for the SQLite 3.54.1, SQLite3MultipleCiphers 2.6.1
and SQLCipher v4.20.0 archives without checking their hashes. For the SQLCipher
fork it runs `configure` and `make sqlite3.c -j`, then copies the amalgamation
for compilation; the other two source trees are separate forks. The package's
[`build_openssl.dart`](https://github.com/simolus3/sqlite3.dart/blob/28bd9b4cd33f02cff3ded6836459ba609a6016cc/tool/build_openssl.dart)
configures static libraries, disables SSL/TLS, engines/modules, FIPS, legacy
and multiple algorithms; `no-apps` is commented out. Its
[`build_sqlite.dart`](https://github.com/simolus3/sqlite3.dart/blob/28bd9b4cd33f02cff3ded6836459ba609a6016cc/tool/build_sqlite.dart)
links the OpenSSL `crypto` archive on Android, Linux and Windows, selects
CommonCrypto on Apple, sets the SQLCipher codec/temp-store/init flags, and adds
Windows system libraries. Since `no-apps` is commented out, do not assume the
intermediate OpenSSL install contains only libraries; the SQLCipher build links
`libcrypto`, while the 17 release candidates themselves are SQLCipher library
files, not standalone OpenSSL applications. This distinction still does not
identify the exact archive bytes or close the objects incorporated into each
candidate.

The workflow's source and binary caches key on the download/build scripts,
target and version, not external archive digests. The workflow therefore permits
cache reuse without checking the exact source bytes; no claim is made about a
cache hit for these release assets. Its OpenSSL build uploads `openssl-compiled`
(not the source archive) with one-day retention; the SQLCipher build similarly
uploads `sqlite-compiled` with one-day retention. The inspected workflow and
build scripts do not emit or upload an `ar` member manifest or linker map, so no
generated `libcrypto` member list is retained to map against the candidate
hashes.

The SQLCipher source tree at the unsigned tag commit also contains
[`SQLITE_LICENSE.md`](https://github.com/sqlcipher/sqlcipher/blob/355d4db92d3404e71faa8088d071a71d767807f4/SQLITE_LICENSE.md)
(SHA-256 `595e823c2ada6c839679e693bee1f4d7f88e2d34ac99a913ae41e3d43fb10c7d`), which
states that SQLite source and the `sqlite3.c`/`sqlite3.h` products are public
domain; it identifies BSD-style licenses on helper build scripts that do not
reach those products. This supports the provisional SQLite classification, but
does not prove which source bytes reached the candidate binary.

The [OpenSSL tag's root listing](https://api.github.com/repos/openssl/openssl/contents?ref=2f4e3a5fec05394068cfa7379890ab552483a8a6)
(response SHA-256 `afbda0fea57670542fd980184eacda30c98eb72011e64f2a7fe58c8c0af68fc0`)
contains `LICENSE.txt` and [`ACKNOWLEDGEMENTS.md`](https://github.com/openssl/openssl/blob/2f4e3a5fec05394068cfa7379890ab552483a8a6/ACKNOWLEDGEMENTS.md).
The latter's exact fetched bytes (SHA-256
`58dee45791f007ced048114717f86672778fe75c551827c57e760861446ce3c3`) say only
to see the live Thanks page; it is not a static third-party license inventory.
The full `LICENSE.txt` (SHA-256
`7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a`) is
Apache-2.0 text: section 4(a) requires a copy of the license, 4(c) requires
retention of pertinent notices in distributed source, and 4(d) addresses
attribution from a `NOTICE` file if the Work includes one in its distribution.
The root listing has no root-level `NOTICE`; that does not establish that no
nested or build-specific attribution applies.

Unverified GitHub Contents API views at the unsigned tag commit list 161 direct
entries (74 directories) under `crypto/` (response SHA-256
`a472b3e00a511400cd0e5b81943fe5fcb06077c9be109be2c6f4131471fe0ae0`) and 15
under `providers/` (3 directories; response SHA-256
`4385a708fa9008b8140fe38040a98fa85102424f7d8d926b5f6b8dbd4143cb36`). A scan
of those immediate names found none matching `license`, `notice`, `copyright`,
`copying`, `acknowledgements` or `third-party`. The complete recursive tree at
that commit (first-party fetch receipt
`9264df279f48f40ac4be3ba311d59a64b1505a7f2a5c6b38371b7fb241724730`, response
SHA-256 `eb2bb472d36ea7b8fa2f06ea7f7031b6bcb3f78ee13442a884d7bbbcb32aa794`,
6,456 entries, `truncated: false`) has six blob paths matching those patterns:
`ACKNOWLEDGEMENTS.md`, `LICENSE.txt`, `crypto/x509/v3_usernotice.c`,
`external/perl/Text-Template-1.56/LICENSE`, `test/certs/ext-userNotice.pem`, and
`util/perl/OpenSSL/copyright.pm`. The nested
`external/perl/Text-Template-1.56/LICENSE` first-party bytes (receipt
`9c0bf477a27eb25a059ef643e2279111693623dad5b66f87559f90efc706b32b`, SHA-256
`9837f05336ef3cbacb6a96e1672a0426d81ad01191f214b8d48e22ca62338181`) place
Text::Template under Perl's dual GPL-1.0-or-later/Artistic-1.0 terms. That is a
Perl package in the source tree, not evidence that GPL-family code is embedded
in the candidate `libcrypto`; no generated-member mapping was established. The
path inventory does not read every file's contents.

The fetched [`crypto/build.info`](https://github.com/openssl/openssl/blob/2f4e3a5fec05394068cfa7379890ab552483a8a6/crypto/build.info)
(SHA-256 `7fe0a2309baab3dc4201271d5e47d47f664ff15dc694905bb6849aae2ff7d50e`)
and [`providers/build.info`](https://github.com/openssl/openssl/blob/2f4e3a5fec05394068cfa7379890ab552483a8a6/providers/build.info)
(SHA-256 `0710a7b3a513566a14bfe3a7fc8f8fe157d41f1ecb1af4e751c94bfca7ac5b7b`)
show source-level build metadata for `libcrypto`: the default and base provider
are built into it, while FIPS and legacy builds are conditional. The package
recipe disables FIPS and legacy and links static `libcrypto`, so the candidate
is not established as containing only a minimal AES object. These unverified
manifests do not identify the generated object/member set for the candidate;
exact embedded code and required attribution remain unresolved.

| Upstream source at [package commit `28bd9b4cd33f02cff3ded6836459ba609a6016cc`](https://github.com/simolus3/sqlite3.dart/commit/28bd9b4cd33f02cff3ded6836459ba609a6016cc) | SHA-256 |
|---|---|
| `.github/workflows/compile_sqlite.yml` | `aa1b6f704441343a0ae26b3105dc2547cce9bf618b2f8b0afffa6ad5bd40672b` |
| `tool/download_sqlite.dart` | `eee9da6fdb8a34938a635bcaa3ff2c682df0cfb414a0577dcf530f94ddbeb0d4` |
| `tool/build_openssl.dart` | `ba0abd6df0914be382767d4868c7818da7c77f349eabc9f87fe07ab05f405b3f` |
| `tool/build_sqlite.dart` | `9fae2ddddb8e01fd05236cc438e9bcf1e0d34acc0fdd7019ca8cefdc8c40f635` |
| `tool/generate_sbom.dart` | `be2930ea2f2b0a4d8e8ca19d50983566f8b8816ef8b54e1845d1a5f270f2ff9d` |

The SBOM generator itself emits SQLCipher/OpenSSL components with the singular
`license` property and without required `type`/`name`, matching the malformed
BOM payload. A schema-level check of the [CycloneDX 1.7 JSON
schema](https://raw.githubusercontent.com/CycloneDX/specification/1.7/schema/bom-1.7.schema.json),
SHA-256 `df472ef4aaf593904c479293723a1a5c191d6672715c93b3c0b5c318f3914221`,
confirmed those constraints. The fetched attestation response includes temporary
signed bundle URLs; only the response digest and safe parsed facts are recorded
here, not the raw body or those URLs. Treat all attestation payloads as
unverified until a trusted verifier checks them.

Package source: <https://pub.dev/packages/sqlite3/versions/3.9.0>.
The local pub-cache archive-hash record is
`b1ec21d306ddbec59a88ae3682ad81728561f7105db78fea0fdd67f06911a519`;
the archive itself was not rehashed. The following are SHA-256
hashes of the actual cached package-file bytes inspected, relative to that
package (not hashes inferred from documentation):

| Package file | SHA-256 |
|---|---|
| `LICENSE` | `67e5d73a3a0c6e41f33d688a672b1161bf7f16e04da9ae48a7a14f1ba7436a4d` |
| `doc/hook.md` | `ee110e35a7885a1b81bbab2b263a694d491f0d65d277e70a70878ab2c1b9151c` |
| `lib/src/hook/asset_hashes.dart` | `f95b40332e3087c1a0f5c1a75729b511305903ee0e07e5ebfb70b6d4b22b37fc` |
| `lib/src/hook/assets.dart` | `2934c9e63b5cd9205d460ce2a08347c06352e92b91ccc1527eff87326b0cad69` |

## Exact candidate inventory

`OpenSSL` below denotes the observed 4.1.0 version string, not license approval.
Linkage groups resolve to the dependency table in the next section.

| Release filename | SHA-256 | Provider evidence | Linkage group |
|---|---|---|---|
| `libsqlcipher.arm.android.so` | `0999b58c9d7b08a08d840fecebe6a820d8cc9dfb59197ca68ff27e5514c768ba` | OpenSSL | Android |
| `libsqlcipher.arm.linux.so` | `e7beae4c21d22ceb9e15a910567b7c0047b3860a92f1a4885c73b623bbc9cbaa` | OpenSSL | Linux arm |
| `libsqlcipher.arm64.android.so` | `e615e2750c5fa455d5a7e70fe4df86c3a2f5696367ceb021d46a9262120df046` | OpenSSL | Android |
| `libsqlcipher.arm64.ios.dylib` | `3ce5dec3e52c008ec33eadfd45ae441ca6c2ca82643cf6fd191a8f228b7192e1` | CommonCrypto | iOS / simulator |
| `libsqlcipher.arm64.ios_sim.dylib` | `4449e5c5078e768bdf6ba874992a5b14770f83876cc84ebda7fa0b4ca3e8d900` | CommonCrypto | iOS / simulator |
| `libsqlcipher.arm64.linux.so` | `b1c9d3d0b7238dcd582b02cd4dbca1df1ec5b4dd8786925a4dab8740e65ebd59` | OpenSSL | Linux arm64 |
| `libsqlcipher.arm64.macos.dylib` | `aaf15ee60b099fbe9f582e6ef5b998836294be14ccfc0aa0a889534fd381b49c` | CommonCrypto | macOS |
| `libsqlcipher.ia32.android.so` | `4b0627b0be57b08691603f095006691d7751d04571f34335e934dccd80dea625` | OpenSSL | Android |
| `libsqlcipher.ia32.linux.so` | `479738249f4a284bd404b435e7f6f859367ec16186619eadc83e65cd56b9973e` | OpenSSL | Linux ia32 |
| `libsqlcipher.riscv64.linux.so` | `8adcac0d3e6d2ad50499102e44c487d095bcdc10076d697332a7d647594f9a2d` | OpenSSL | Linux riscv64 |
| `libsqlcipher.x64.android.so` | `bae3621c9f0417583e2234ec93eab65e85bf91d6c8131b7db38403a83a59507b` | OpenSSL | Android |
| `libsqlcipher.x64.ios_sim.dylib` | `8fbf45bfdcbbe22a28022da91f9495cc3a84f328ec552540b8f0213bb09ef212` | CommonCrypto | iOS / simulator |
| `libsqlcipher.x64.linux.so` | `e03c3c8aa519ce581bff88d7203bf7ef101f876750acd4e0a7bf2cf055aae0f1` | OpenSSL | Linux x64 |
| `libsqlcipher.x64.macos.dylib` | `83aa3d4af0685fae2f0f30aba7f0c9a424cdc5ae488e5d81377c8e6a441db76a` | CommonCrypto | macOS |
| `sqlcipher.arm64.windows.dll` | `da1d11406e219a7c3ad50df0b0fe931ea9e4533599cf203abf7e7a554f192011` | OpenSSL | Windows arm64 |
| `sqlcipher.ia32.windows.dll` | `8e4345254fcb1e8c4178a7499fad50aaa50326637e77a6aa6ca8656068155bcd` | OpenSSL | Windows ia32 |
| `sqlcipher.x64.windows.dll` | `b35f4c3f69f125e7fd6ac2983af8423915cc03aa17102be9abb801258c865122` | OpenSSL | Windows x64 |

## Platform-runtime boundary

These are direct ELF `DT_NEEDED`, PE import-directory or Mach-O dependent-dylib
entries, not a recursive dependency closure or an enumeration of libraries a
program could load dynamically. The PE delay-import directory was empty for all
three DLLs. ELF entries were inspected with `readelf`; PE RVA/section mapping and
Mach-O load commands were decoded directly from the binary headers, including
ARM64 Windows rather than assuming it matches x64. ARM64 Windows does not have
the `USER32.dll` / `ADVAPI32.dll` imports observed in the other two Windows ABIs.

| Linkage group | Direct dependencies |
|---|---|
| Android | `libm.so`, `liblog.so`, `libdl.so`, `libc.so` |
| Linux arm | `libm.so.6`, `libc.so.6`, `ld-linux-armhf.so.3` |
| iOS / simulator | `/System/Library/Frameworks/Foundation.framework/Foundation`, `/System/Library/Frameworks/Security.framework/Security`, `/usr/lib/libSystem.B.dylib`, `/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation` |
| Linux arm64 | `libm.so.6`, `libc.so.6`, `ld-linux-aarch64.so.1` |
| macOS | `/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation`, `/System/Library/Frameworks/Security.framework/Versions/A/Security`, `/usr/lib/libSystem.B.dylib`, `/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation` |
| Linux ia32 | `libm.so.6`, `libc.so.6`, `ld-linux.so.2` |
| Linux riscv64 | `libm.so.6`, `libc.so.6`, `ld-linux-riscv64-lp64d.so.1` |
| Linux x64 | `libm.so.6`, `libc.so.6`, `ld-linux-x86-64.so.2` |
| Windows arm64 | `CRYPT32.dll`, `WS2_32.dll`, `bcrypt.dll`, `KERNEL32.dll` |
| Windows ia32 | `CRYPT32.dll`, `USER32.dll`, `ADVAPI32.dll`, `WS2_32.dll`, `bcrypt.dll`, `KERNEL32.dll` |
| Windows x64 | `CRYPT32.dll`, `USER32.dll`, `ADVAPI32.dll`, `WS2_32.dll`, `bcrypt.dll`, `KERNEL32.dll` |

The platform providers are distinct from the SQLCipher/OpenSSL code inside the
candidate. The system libraries in the table above are not proposed for bundling;
these records classify their provider/linkage, not app distribution rights.

| Platform runtime | Provider and terms evidence | Distribution scope / status |
|---|---|---|
| Android | Android NDK's [stable native APIs](https://developer.android.com/ndk/guides/stable_apis) document libc, libm and libdl as platform APIs (page SHA-256 `58f5e7da230c40e739b21999c4c51790dc08be2b8f5b582ada3ce0bf465f2fb0`). AOSP Bionic's [`libc/Android.bp`](https://raw.githubusercontent.com/aosp-mirror/platform_bionic/731631f300090436d7f5df80d50b6275c8c60a93/libc/Android.bp) at commit `731631f300090436d7f5df80d50b6275c8c60a93` (SHA-256 `437ec370a9dc1aefdfda60f982954ba904a20ca4d0ee5e79ff124be1eb2687ea`) declares multiple license kinds for libc (Apache-2.0, BSD, ISC, MIT, legacy notice and unencumbered) and references a NOTICE file. | OS-provided; no Android system libraries are bundled by this audit. Exact device runtime and applicable app-distribution terms are not selected; approval pending. |
| Apple | Candidate load paths point to `/System/Library/Frameworks` and `/usr/lib/libSystem.B.dylib`. Apple's archived [system-framework overview](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/OSX_Technology_Overview/SystemFrameworks/SystemFrameworks.html) (SHA-256 `b9be6e8b350cda7a0b142455dd78f7353da1f41412aafad1765bd83417975380`) identifies `/System/Library/Frameworks` as the system framework location. | OS-provided; no Apple framework is bundled. Applicable current Apple platform/developer terms and approval remain unreviewed. |
| Windows | Candidate imports are Windows system DLLs. Microsoft documents that Windows functionality is provided by DLLs ([DLL overview](https://learn.microsoft.com/en-us/troubleshoot/windows-client/setup-upgrade-and-drivers/dynamic-link-library), SHA-256 `45491cca3a35f4095ae9902e2043435b78cd0ad1592172ab5765e922df0dc760`) and publishes a specific [Windows SDK redistributable list](https://learn.microsoft.com/en-us/legal/windows-sdk/redist) (SHA-256 `146ab6547cf7c274b00fbae7c4f67bba14281296bd0f24688841a46104e67a1e`). The listed imports do not appear in that SDK redist list. | OS-provided; the candidate does not bundle those DLLs. Applicable Windows OS terms and approval remain unreviewed. |
| Linux | ELF imports name host `libc.so.6`, `libm.so.6` and the dynamic loader. glibc [`COPYING.LESSERv2`](https://raw.githubusercontent.com/bminor/glibc/04e750e75b73957cf1c791535a3f4319534a52fc/COPYING.LESSERv2) at commit `04e750e75b73957cf1c791535a3f4319534a52fc` is LGPL-2.1 text (SHA-256 `20e50fe7aae3e56378ebf0417d9de904f55a0e61e4df315333e632a4d3555d95`); it is not a digest or license inventory for a particular host runtime. | Kotoha does not currently build a Linux desktop app. No Linux runtime is approved; identify the supported distribution and review its runtime terms before distribution. |

None of these system libraries is selected as a bundled product dependency. Platform
versions and the OS-specific terms applicable to a Kotoha distribution still require
review and approval; system linkage does not establish a permissive code category or
waive policy. The Linux runtime is specifically not treated as a permissive finding.

## License closure under the policy

Unknown below means **no selected license branch and no approval**, not a
permissive default. Native source identities and complete license/notice bytes
must be tied to the build that produced these exact artifact hashes.

| Component / distribution scope | License expression / selected terms | Classification and full-text evidence | Notices / missing evidence |
|---|---|---|---|
| `sqlite3` 3.9.0 Dart wrapper and hook; prospective bundled product dependency | `MIT` / `MIT` | Permissive: inspected the complete package `LICENSE` (digest above). It grants use, modification and redistribution, requires preservation of copyright and permission notice, and disclaims warranty. | Preserve the complete MIT text, including Copyright (c) 2020 Simon Binder. This covers the wrapper/hook, not the native closure. Not presently bundled. |
| SQLCipher 4.20.0 native code; prospective bundled product dependency | `BSD-3-Clause` / `BSD-3-Clause` (provisional source selection) | Permissive: full upstream text at <https://raw.githubusercontent.com/sqlcipher/sqlcipher/355d4db92d3404e71faa8088d071a71d767807f4/LICENSE.md>, SHA-256 `2a2826f6acf46fa650730cf42cbb22a642be33a7ef119c9c4f4bf6daf3bef48e`. It contains source/binary notice requirements, a no-endorsement condition, and warranty/liability disclaimers. Candidate version string matches `4.20.0`, but source-to-binary provenance is not verified. | Bundle the complete text, including Copyright (c) 2025, ZETETIC LLC. This provisional source classification is not approval of the full binary closure; no native notice is delivered yet. |
| SQLite code inside SQLCipher; prospective bundled product dependency | SQLite public-domain dedication / `public-domain` (provisional) | Public-domain: upstream SQLCipher v4.20.0 `SQLITE_LICENSE.md` at commit `355d4db92d3404e71faa8088d071a71d767807f4`, SHA-256 `595e823c2ada6c839679e693bee1f4d7f88e2d34ac99a913ae41e3d43fb10c7d`, states that SQLite source and `sqlite3.c`/`sqlite3.h` products are public domain. Official <https://sqlite.org/copyright.html> text, SHA-256 `44ca9f793055c8e32fc65f65a4f5bcf813a33f5bdaaa084067dd617a4ed3cc70`, agrees. SQLCipher release notes identify SQLite 3.54.1, and the candidate contains `s3.54.1`; exact incorporated source revision and extensions are not verified. | Retain the public-domain dedication as a user-accessible notice if included; inspect extensions separately and tie the code to the release source before approval. |
| OpenSSL code included in Android, Linux and Windows candidates; prospective bundled product dependency | `Apache-2.0` / `Apache-2.0` (provisional source selection) | Permissive: full upstream `openssl-4.1.0/LICENSE.txt` text at <https://raw.githubusercontent.com/openssl/openssl/2f4e3a5fec05394068cfa7379890ab552483a8a6/LICENSE.txt>, SHA-256 `7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a`. Candidate binaries contain the `OpenSSL 4.1.0` version string and OpenSSL implementation symbols; source-to-binary provenance and the complete embedded component set remain unverified. | Provide the complete Apache license. The pinned `ACKNOWLEDGEMENTS.md` links to a live Thanks page, not a static inventory; the direct source-name scan and build manifests do not establish all attribution obligations or the exact static `libcrypto` member set. |
| Apple CommonCrypto and all direct OS dependencies above; platform-provided runtime candidates | Unknown / none selected | Provider/linkage recorded above; applicable terms, redistribution evidence and approval pending for each target runtime. | Review the supported platform's SDK/runtime terms and notice obligations; do not copy OS libraries into the application as a substitute. |

The versioned upstream evidence provisionally classifies the Dart wrapper as MIT,
SQLCipher as BSD-3-Clause, OpenSSL as Apache-2.0, and SQLite as public domain. These
source-level selections do not approve a bundled candidate: source/build provenance,
the complete embedded component set, platform-runtime terms and native notice delivery
remain unresolved. No paid, unknown or GPL-family term is approved for distribution.

## §9.5 portable backup: primitives and in-memory candidate

[Offline tests](../test/portable_backup_primitives_test.dart) use the existing
`sodium` 4.0.3 public `sodium_sumo.dart` API, not SQLCipher or device keys.
All 25 portable backup tests passed offline (`commands/b52fc186ff4f4fdfa6669d131799c10a`).
They check binding behavior, not performance, portability or loaded binary identity.
The [Windows checkpoint](#completion-gate) passed both upstream vectors and
the compound sodium fixture (Argon2id-derived key and XChaCha20-Poly1305
with exact UTF-8 input) alongside CNG draft AEAD tests. This checks the Flutter
test runtime, not libsodium identity in the Windows Release ZIP or release approval.

The macOS export permissions matrix schedules the primitive tests after the
architecture and permissions checks on arm64 and x86_64. Each architecture's
stage summary records `backup_primitives_test` separately from `permissions_test`.
Hosted run `49039707973` at `e7b24721` (which contains the independent fixture
commit `3147663`) completed the Linux Flutter, Windows debug and both macOS
permissions jobs successfully (`vcs-read/ddb323b86a564d6fa09ec3e25b73e7b2`),
and those jobs schedule the primitive tests including the fixture, binding a
hosted exercise of the one experimental decode. Passing fixtures would not establish
entropy quality, release binary identity or production approval.

Pub lock SHA-256 `39e680be4e56282ed3545c1d4e2daec0230ee8db6358b3647e1ece89c72728b4`;
nested `3rdparty/libsodium-1.0.21-stable.tar.gz` SHA-256
`d7554ece208ff9a49b27ec9c82fd2c88058655fb8fbed2eebea6011048a24dfd`.
Selected file SHA-256 values (Dart relative to `lib/src/ffi/api/`, vector
data relative to `libsodium-stable/test/default/`):

| File | SHA-256 |
|---|---|
| `randombytes_ffi.dart` | `c97eb15d83e9ec0f4e001fd8a12648fbbc3b1cb28c04e64be453cd5be4074edb` |
| `sumo/pwhash_ffi.dart` | `6e3595caa6480d81624e268da71040f10882c7cddbbc3113647ad31e10c5bbfd` |
| `aead_xchacha20poly1305ietf_ffi.dart` | `164f111ee1d6fcea1ac936280e40d361573d74a3b45e08c19e973d51c059cc9d` |
| `aead_base_ffi.dart` | `a0597af075eeafdf42686733a9ae428af198219d32c3f1c304234d6e619bf5c2` |
| `pwhash_argon2id.c` | `102145b6b08e33e6ad77609ee095f294665f1f34467b0808e7333823d512d17e` |
| `pwhash_argon2id.exp` | `cc71bbb6734516707d61d64944883803688857edc7383bc0d273646fa603beeb` |
| `aead_xchacha20poly1305.c` | `e6c8bd9b6f598e9b3fa0878348720744c65bc6b56bcb4a02e8cf01fd7af254d7` |
| `aead_xchacha20poly1305.exp` | `44e612e499dd6c89e34390b1d42b1ff3ec660d911f53c242e56be8c3ee8715a4` |

- `SodiumSumoInit.init()` on FFI exposes synchronous `crypto.pwhash`.
  `PwhashFFI` validates lengths and costs before `crypto_pwhash`. The C
  `tv()` case at index 6 uses this source's default; Dart pins `argon2id13`.
  Preserve all 34 input bytes via an `Int8List` view, the first 16 salt bytes
  consumed by the primitive, and all 231 output bytes (`.exp` line 7).
  `opsLimit` is passes (1); `memLimit` is bytes (1,631,659). Native
  `crypto_pwhash/argon2/pwhash_argon2id.c` passes floor(bytes / 1024) KiB
  and parallelism 1 to `argon2id_hash_raw`. These are cheap test inputs,
  not recommended settings. The source headers allow 1 through 2³²−1 passes,
  0 through 2³²−1 password bytes, output from 16 to min(`SODIUM_SIZE_MAX`,
  2³²−1) bytes and memory from 8192 bytes to a `SIZE_MAX`-dependent maximum.
  Query binding limits; legal values need not fit available resources.
- `crypto.aeadXChaCha20Poly1305IETF` dispatches through `AeadBaseFFI` to
  `crypto_aead_xchacha20poly1305_ietf_encrypt` and `_decrypt`. First vector:
  32-byte key, 24-byte nonce, 12 bytes of associated data, 114 message bytes;
  compare the first 130 `.exp` bytes (ciphertext plus 16-byte tag) and decrypt
  them. Changing AD, ciphertext or tag separately raises `SodiumException`.
  Native message ceiling is `SODIUM_SIZE_MAX` minus 16, not a safe input cap.
- A synthetic combined vector from the staged Linux libsodium C ABI
  (`commands/c7bfa859319b40ab9eb7b7e176c0c872`) checks a separate binding,
  not an independent algorithm implementation. Argon2id13 derives a 32-byte
  `SecureKey` from UTF-8 `月 e\u0301 🌙` (`e69c882065cc8120f09f8c99`), salt
  bytes 0–15, ops 2 and 1 MiB. The test passes the handle directly to AEAD
  with nonce bytes 16–39 and ASCII AD `fixture`, compares ciphertext and tag
  and decrypts the reference to UTF-8 `こんにちは\nمرحبا`. Deriving with
  precomposed `é` instead fails authentication. This tests byte sensitivity,
  not a normalization policy, backup format or production cost profile.
- [openPortableBackupCandidate](../lib/portable_backup_preflight.dart) runs
  synchronously on already buffered bytes. Before Argon2id13 it checks actual
  lengths with `admitsPortableBackup`, requiring an exact local profile ID,
  passes and memory in bytes, binding KDF ranges, 16-byte salt, 24-byte nonce
  and at least the 16-byte tag. Only the fixture enables it: inclusive maxima
  of 12 password bytes, 7 AD bytes and 42 combined bytes.
- `sealPortableBackupCandidate` takes its profile only from trusted local limits.
  It rejects missing policy and empty recovery bytes and checks the same bounds
  (including plaintext length plus the tag) before randomness or derivation.
  Each admitted call requests a salt and nonce with sodium `randombytes.buf`
  and returns them with the combined ciphertext and tag on success. Tests open
  repeated seals of the same fixture with distinct salts and nonces, and a
  tag-only result for empty plaintext and AD.
- `openPortableBackupStream` checks the declared combined length and other
  inputs against the same limits before allocating buffers or listening. It
  snapshots password, salt, nonce and AD, copies chunks into one declared-size
  buffer and clears its password copy in `finally`. Short reads, excess bytes,
  invalid byte values and stream errors return null without source details;
  early rejection cancels the subscription. Only exact, clean EOF invokes the
  buffered candidate. This is not incremental decryption: budget for the full
  ciphertext, plaintext, native copies and KDF memory. The source must bound
  chunk size, queuing and read time; a stalled stream can retain the buffers.
- Seal and open share key derivation, pass the key directly to
  XChaCha20-Poly1305 IETF and dispose it in `finally`. Both return null on
  preflight rejection or `SodiumException`. Open returns only authenticated
  plaintext on success. Tests reject absent policy,
  a 41-byte combined cap on the valid vector, and individual changes to salt,
  nonce, AD, ciphertext, tag or recovery bytes. The raw helpers use only supplied AD.
- `sealManifestBackupCandidate` and `openManifestBackupCandidate` wrap those
  buffered helpers. The entire public header is the exact AEAD associated
  data. In order, without padding or trailing bytes, it contains ASCII
  `KOTOHA-BACKUP` (13 bytes), version 1 (u8), required capability mask (u32),
  profile ID byte count (u8), that many case-sensitive ASCII bytes matching
  `[A-Za-z0-9._-]{1,255}`, passes (u32), memory bytes (u32), then combined
  ciphertext-plus-tag length (u32). Integers are unsigned big-endian; values
  outside their fields are rejected, not truncated. Salt and nonce remain
  separate inputs to the KDF and AEAD respectively. Use only public profile
  names and capability flags; private metadata belongs inside the plaintext
  to be encrypted. The header reveals size, costs and required features.
- Manifest sealing and opening require nonempty recovery bytes; collection
  needs no secret. All three require trusted local limits and
  an explicit trusted u32 supported mask covering every required bit. Before
  derivation, all opens compare the full header with its canonical encoding
  from the local profile, admitted bits and buffered or declared combined length.
  `openManifestBackupStream` passes that owned encoding to `openPortableBackupStream`;
  header and limit checks precede ciphertext allocation and subscription. The
  declared length must match the bytes received at clean EOF. Only successful
  authentication releases plaintext and required bits together. Tests pin
  the bytes, substitute another supported mask and reject malformed headers
  even when sealed with valid tags.
- `sealManifestBackupEnvelope` emits the sealed fields as one experimental
  stream: header, 16-byte salt, 24-byte nonce, then combined ciphertext and tag.
  `collectManifestBackupEnvelope` sizes the header from the trusted profile and
  rejects missing policy before listening. It checks the complete header and
  declared combined length before allocating the body. The same bounded reader
  as `openPortableBackupStream` keeps one subscription across all fields and
  waits for exact, clean EOF without a password or key derivation. The returned
  candidate owns its buffers but remains untrusted. `openManifestBackupCandidate`
  rechecks the header, mask and limits and authenticates without another
  collection buffer. `openManifestBackupEnvelope` checks password length before
  listening and combines these two operations. Tests cover every split,
  interleaved empty and single-byte chunks, tampering, truncation, trailing
  data, errors at field boundaries and early cancellation. The same source
  and memory limits apply.
- The fixed 120-byte restore vector was generated once with Python `struct`
  and explicitly typed `ctypes` calls to native libsodium 1.0.21, without the
  Dart writer (`commands/88965b6c0d934409bf00027f04018286`). To reproduce,
  use `struct.pack('>13sBIB7sIII', b'KOTOHA-BACKUP', 1, 2, 7, b'fixture', 2, 1048576, 42)`
  as AD. Derive 32 bytes with `crypto_pwhash` (Argon2id13, two passes,
  1048576 bytes, salt `bytes(range(16))`) from UTF-8 `" 月e\u0301🌙 "`
  (`20e69c8865cc81f09f8c9920`). Encrypt UTF-8 `"こんにちは\nمرحبا"` with
  `crypto_aead_xchacha20poly1305_ietf_encrypt` and nonce `bytes(range(16,40))`.
  Concatenate AD, salt, nonce and combined output. Restore checks authenticated
  mask `2` and exact payload bytes, not workspace decoding. This independently
  checks framing, not a second crypto implementation or a stable file format.
  Fixed inputs and low costs are for public synthetic tests only.
- In locked `sodium` 4.0.3, `lib/src/ffi/api/randombytes_ffi.dart` (`buf`)
  and `aead_base_ffi.dart` (`encrypt`, `decrypt`) return native views via
  `asListView(owned: true)` (a sublist view for decryption). `bindings/sodium_pointer.dart`
  attaches `sodium_freePtr` as the typed list finalizer. Returning a native-backed
  `OpenedManifest` from `Isolate.run` crashed the Linux Flutter test process
  even in isolation (`commands/21266e0ed51b484d8fcd2d426a0a5b6b`). The native
  cause remains unconfirmed.
- The buffered helpers copy each result once into Dart-owned bytes. Budget
  for an extra combined ciphertext and tag plus 40 bytes of salt and nonce
  on seal, or an extra full plaintext on open, alongside native allocations.
  Open clears provider plaintext in `finally`; callers must clear the returned
  copy after use. This does not guarantee erasure of all copies.
- Linux Flutter tests restore the independent vector directly and via
  `Isolate.run`, and open a worker-sealed candidate in the caller. Each worker
  initializes its own sodium after test-isolate initialization. Only Dart data
  returns; the caller checks mask `2` and exact plaintext and clears it in
  `finally`. Workers encode a public constant locally, not a passphrase sent
  from a UI. Isolates share a process; these tests show neither secret
  isolation nor cleanup of UI, keyboard, message or runtime copies. They do
  not establish the crash mechanism or cover
  simultaneous initialization, concurrent derivations, cancellation or memory
  admission.
- The [experimental workspace helpers](../lib/workspace_backup.dart) require
  explicit trusted limits and a nonzero uint32 workspace capability mask.
  `sealWorkspaceBackupEnvelope` emits encrypted fields; for restore, finish
  `collectManifestBackupEnvelope` before calling `restoreWorkspaceBackupCandidate`.
  A stalled stream therefore cannot retain encoded recovery bytes on this path.
  Both operations use `withRecoveryPassphrase` synchronously inside its callback.
  Without trusted limits, or for empty text or unpaired UTF-16 surrogates,
  the helper rejects before encoding. It counts exact UTF-8 bytes against the local maximum and
  provider password range before allocating the encoded buffer. No trimming,
  normalization or replacement occurs. Dart 3.13.7 `lib/convert/utf.dart`
  routes `utf8.encode` through `Utf8Encoder.convert`, which allocates three
  bytes per UTF-16 unit and returns a `sublist` copy without clearing the
  scratch buffer. Instead the helper writes validated scalars directly into
  one exact-size `Uint8List`. Its `finally` overwrites that list on return or
  throw, including asynchronous failure. One-step stream and envelope opens each
  take their own snapshot and clear it in `finally`; a stalled read can
  retain both lists. Callbacks must not retain bytes or leave work pending.
  This cannot erase immutable strings or guarantee cleanup on isolate exit.
- Restore uses the configured identity as the supported mask and requires
  exact equality after authentication, before [draft decoding](../lib/workspace_payload.dart).
  The tests collect with mask `3` but select workspace `1`: `0` authenticates
  without selecting a codec, and `2` and `3` are unsupported on open. Wrong
  recovery text, tampering and mask mismatches return null. Duplicate members
  and unsupported versions under the right identity raise a `FormatException`
  without source data. No production assignments, UI or persistence are provided.
- The workspace round-trip and a fixed 342-byte public synthetic envelope
  check source fields and ordered translation languages, text and review flags
  directly, without `toJson`. The latter was packed once without Dart using
  Python `struct`, `json` and typed `ctypes` against the Linux Flutter test
  asset (libsodium 1.0.21, `commands/4c10cc29089d4d3c82093fd20f877981`).
  Repeat the 120-byte recipe with mask `1`, combined length `264`, salt
  `bytes(range(40,56))` and nonce `bytes(range(56,80))`. Base64 encodes the
  complete test envelope only. The 248 plaintext bytes are UTF-8 of the
  following line without newline (`json.dumps` with `ensure_ascii=False`,
  `separators=(',', ':')`, in shown order):

  ```json
  {"format_version":2,"source_language":"日本語","source_text":"こんにちは🌏","translations":[{"target_language":"العربية","text":"مرحبا","needs_review":false},{"target_language":"Français","text":"Salut","needs_review":true}]}
  ```

  This checks one experimental workspace decode, not independent crypto,
  canonical JSON, product format approval or production KDF parameters.
- Before serializing a draft, seal shares collection’s password-free check of
  the manifest ID, wire and provider cost ranges, supported mask, header AD
  budget and room for the tag. Seal requires positive payload capacity:
  the lesser of the configured combined limit and uint32 maximum minus the
  tag. Final admission checks the actual fields. Excess JSON UTF-8 raises a sanitized
  `FormatException`. Both helpers clear owned plaintext in `finally`.
  DraftStore leaves encoding uncapped.
  `JsonUtf8Encoder` avoids a full JSON string. Each slice is checked before
  copying; the sink clears emitted slices even on rejection and clears owned
  chunks after assembly or failure. Successful assembly holds both chunks and
  exact output (roughly twice the encoded bytes plus bookkeeping); the caller
  clears the output. The `translations` value of `toJson()` is a read-only
  view that converts each card only when the encoder reads it, so a rejected
  or interrupted encode does not build every card map; the encoder still
  buffers about 256 bytes before the sink sees a slice, so the stop happens at
  a flush boundary. The cap does not bound process memory: the draft,
  translation list, one in-flight card map and the encoder scratch (including
  a chunk crossing the limit), and decode strings and objects are separate.
  Clearing is best effort, not guaranteed erasure of managed or SDK-internal
  copies.
- `_withBackupKey` passes an `Int8List.sublistView`, not another copy.
  In `lib/src/ffi/`, `api/sumo/pwhash_ffi.dart` validates before allocation,
  then `bindings/sodium_pointer.dart` (`fromList`, `fill`) copies password
  and salt to `sodium_allocarray` storage and requests read-only protection.
  Setup errors dispose the affected pointer. `PwhashFFI.call` disposes both
  acquired inputs in `finally` and its allocated `SecureKeyFFI` on exceptions
  including a failed native status. On success the app disposes the returned
  key in `finally` even if AEAD fails. Only the upstream KDF vector test
  reads the derived bytes with `runUnlockedSync`.
- Disposal (`api/secure_key_ffi.dart`, `SodiumPointer.dispose`) calls
  `sodium_free`. In the pinned archive's `src/libsodium/sodium/utils.c`,
  the `HAVE_ALIGNED_MALLOC` path calls `sodium_munlock`, which calls
  `sodium_memzero` before attempting unlock. Locking is best effort. The
  fallback just calls `free`; disposal alone does not prove a wipe.
- Under `src/libsodium/crypto_pwhash/argon2/`, `pwhash_argon2id.c` zeros
  output on entry. `argon2.c` borrows the password and wipes its temporary
  hash before freeing it both after copying success output and on
  `argon2_ctx` error. `argon2.h` sets `ARGON2_DEFAULT_FLAGS` to zero:
  `argon2-core.c` does not clear the input password or wipe the block region
  and pseudo-random array before release. Workspace allocation failures
  precede initial hashing and release acquired workspace. Explicit seed and
  final block wipes do not establish erasure of all intermediates. These
  are source paths, not target binary or crash-cleanup guarantees.

**Synchronous cost.** `_withBackupKey` calls Argon2id13 on the calling
isolate, even after asynchronous stream intake. In a shared Linux x86_64
sandbox, the local Flutter native asset (libsodium 1.0.21, SHA-256
`43ea5a19e3f33348d74478e292e3311498ec87f952fafa7454f510d5b02a272c`)
reported interactive limits of two passes and 64 MiB. With two passes at
both sizes, three sequential `crypto_pwhash` calls per fresh Python process
(typed `ctypes`, ASCII `public probe`, salt bytes 0–15, 32-byte result) gave:

| Memory parameter | Wall time per call (ms) | Process peak RSS before → after (KiB) |
|---|---|---|
| 1 MiB fixture | 3.72, 8.53, 3.92 | 15,552 → 16,468 |
| 64 MiB interactive reference | 193.65, 359.21, 458.97 | 15,540 → 81,160 |

Even the shortest reference call exceeded eleven 60 Hz frame intervals.
Before UI integration, move derivation off the UI isolate and budget concurrent
work, including buffered payloads, before admission. An isolate does not
reduce process memory or contain a native abort. These are scheduling-sensitive
native observations, not Flutter frame measurements, per-call allocation
counts, target limits or a recommendation to use either profile.

- **Production profile.** `lib/workspace_backup_service.dart` approves
  `argon2id13-interactive-v1` (Argon2id13 at libsodium interactive limits:
  2 passes, 64 MiB) with a 1024-byte passphrase cap, a 256-byte header AD
  cap covering the production manifest header with headroom, and a
  9,437,184-byte combined cap (the 8 MiB document bound plus 1 MiB of
  format/JSON overhead). The interactive limits are libsodium's
  recommendation, measured locally above, not a device guarantee.
  `ProductionWorkspaceBackupService` runs seal and restore derivation in a
  worker isolate (`Isolate.run`): the worker initializes its own sodium
  handle with `SodiumSumoInit.init()` and uses the existing manifest backup
  helpers with capability mask `1`, while the calling isolate only buffers
  the envelope under a hard cap (combined limit plus the largest possible
  manifest header) and returns `Stream.value` bytes or null. All failures
  and rejections return null with no plaintext fallback.
  `openProductionWorkspaceBackupService()` returns the production service
  on native platforms and null only on web, where isolate derivation is
  unavailable. The restore picker
  (`pickBackupEnvelope`) accepts files up to the same envelope cap
  (combined limit plus the largest manifest header) and throws
  `TextDocumentTooLarge` beyond it, so production exports remain
  restorable through the UI. `test/workspace_backup_profile_test.dart` pins a 330-byte
  fixed fixture sealed once under this profile and checks exact restore,
  wrong-passphrase rejection and tampered-envelope rejection with three
  derivations. This does not establish physical-device backup-UI behavior
  or release binary identity, which remain separate.
  The Android production backup route uses the app document bridge
  (`org.kotoha/text_import` SAF open/create) with the same production
  profile and capability mask; the iOS route uses the native document
  flow (bounded sealed bytes open/create in
  `ios/Runner/TextImportPlugin.swift`), bridge round trip covered by
  a simulator test with a simulated picker (scenario added 2026-12-15;
  proof run pending at this revision), covering destination-copy
  survival and same-file readback; Files
  UI/provider behavior and physical-device behavior unverified.

**Typed worker cost (exploratory).** After `flutter pub get --offline
--enforce-lockfile`, a disposable Linux x86_64 probe ran each ASCII shape once
in a fresh `flutter test --no-pub` process. Starting with the draft built,
one `Isolate.run` sealed and collected the envelope, returning the detached
`ManifestBackupCandidate`; a second restored it and returned a
`TextWorkspaceDraft`. Each worker initialized `SodiumSumoInit.init()` and
used the public constant `public probe` with the two-pass 1 MiB fixture.
Both returned drafts matched all original JSON fields in order (checked and
payload bytes measured after sampling). Command records: offline resolution
`339fbd2a00584235a9c6ceb960baf2d0`, probe `610a6c9ab27a4cfcb0024226bfa10f7a`.

| Source / distinct cards | Payload bytes | Baseline | After seal + collect | After restore | Phase ms (seal + collect / restore) |
|---|---:|---:|---:|---:|---:|
| 700,000 characters / 1 | 700,141 | 142600 / 142356 | 156008 / 156292 | 157808 / 158084 | 439 / 156 |
| 1 character / 10,000 | 692,858 | 143428 / 142688 | 159364 / 159624 | 166064 / 165576 | 745 / 486 |

Memory is process `ProcessInfo.currentRss / maxRss` in KiB. The latter is
cumulative, not a phase peak; separate readings sometimes reported current
above maximum, so treat both as approximate. Timings include worker startup
and transfers; the shared sandbox, test runtime, JIT and GC preclude attributing
costs to individual steps. Despite slightly fewer bytes, many cards showed
about 22 MiB versus 15 MiB current RSS growth through restore. Budget for
object count and overlapping live inputs and results, not encoded size alone;
measure representative devices and KDF settings before choosing limits.

**Salt and nonce source (native FFI only).** Run `flutter pub get --offline
--enforce-lockfile`, locate `sodium` in `.dart_tool/package_config.json` and
check the archive above with `sha256sum` before extracting it. Under
`libsodium-stable/src/libsodium/randombytes/` the SHA-256 values are:

- `randombytes.c`: `3740030f60ba85fe192e90bc49ef7c9a6d25de924a28cac88371b1629946e373`
- `sysrandom/randombytes_sysrandom.c`: `cdb19f38c63c2f0f22af3f938669d0843e170e421c14ea64c607e74cc5cba46b`

`sealPortableBackupCandidate` requests the pwhash salt (16 bytes), then the
AEAD nonce (24), before derivation. In `lib/src/ffi/`, `api/sodium_ffi.dart`
provides `RandombytesFFI.buf`: allocate unsigned bytes, call the void
`randombytes_buf` via `bindings/libsodium.ffi.wrapper.dart` and
`libsodium.ffi.dart`, return an owned list view. `sodium_sumo_ffi_init.dart`
checks `sodium_init()`; native `sodium/core.c` already stirs on first init.
Absent a build override or `randombytes_set_implementation`, `randombytes.c`
dispatches to sysrandom, not the deterministic API.

`hook/build.dart` routes the archive through `lib/src/hooks/sodium_builder/`.
Windows uses MSBuild ReleaseDLL or ReleaseLIB; Android, Darwin and Linux use
`configure` with target host, static/shared selection and disabled soname
versions. These builders don't request `--enable-blocking-random` (which
excludes `/dev/urandom`) or override the RNG. Under those source defaults:

- Windows calls Advapi32 `RtlGenRandom` (`SystemFunction036`), not the draft
  CNG adapter. False or a length above `0xffffffff` triggers `sodium_misuse`.
- Android and Linux (`__linux__`) probe 16 bytes with `getrandom` (flags 0;
  `configure.ac` detects libc support, otherwise syscall if `SYS_getrandom`
  and `__NR_getrandom` exist). Unavailable or failed probe selects devices.
  Before device selection, unless `NO_BLOCKING_RANDOM_POLL`, opening
  `/dev/random` successfully leads to a potentially indefinite poll; open
  failure skips that wait. Once selected, `getrandom` must fill each chunk
  (up to 256 bytes); failure is fatal, not another fallback.
- iOS and macOS go directly to devices. Detecting `arc4random_buf` doesn't
  define `HAVE_SAFE_ARC4RANDOM` for Apple. Device selection tries `/dev/urandom`
  then `/dev/random`, checking file type. Reads accumulate partial results;
  both reads and `getrandom` retry `EINTR`/`EAGAIN`.

Device setup failure or incomplete fill calls `sodium_misuse` (`abort()`
after any returning handler), not a Dart `SodiumException` or null result.
Source inspection and differing fixture outputs establish neither target
build flags, linked provider or runtime behavior nor entropy or uniqueness.

[Package notices](model_terms_import.md#verification-library-and-notices)
(BSD-3-Clause and ISC) and [native file review](distribution_evidence.md#libsodium-native-sources)
(including Argon2 CC0 and ChaCha20 reference public-domain statements) have
separate scopes. The fixtures use data, not upstream test code; the native
review does not clear redistribution of the test suite. Exact target build,
linkage, runtime terms and accessible notices still require verification.
The production profile above (`argon2id13-interactive-v1`) is approved and
wired into development-build production routes on desktop (macOS/Windows
desktop picker), Android (system document flow, emulator-proven), and
iOS (native document flow; bridge round trip covered by a simulator
test with a simulated picker — the Files UI itself is unproven; no physical-device
claim). Verified evidence, emulator/hosted/simulator CI only: backup
KDF cross-target fixture CI run `49459921293` (SHA `7c14223f`);
Android backup-route emulator proof CI run `49549501607` (SHA
`5fa40a37`), suite 42/42 including `backup-export-restore-route`;
Android restart proof CI run `49450487803`; iOS backup-route
native-stage simulator proof CI run `49590683726` (SHA `c8cd11ba`,
simulated picker; Files UI unclaimed), composed bridge round-trip
scenario added 2026-12-15 (proof run pending at this revision); backup
worker-readiness gating CI run `49579165062`; single-flight backup
operation owner CI run `49583291202`. No physical-device,
distribution-signing, notarisation, or release-readiness claim
follows. Remaining gates stay required and unclosed, and
development-build implementation does not close them: Keychain
creation under distribution signing, complete native
license/provenance closure, and physical-device/runtime proofs.

## Completion gate

The vendor-prebuilt SQLCipher binaries remain unselected and unapproved. Their
exact source/build provenance, embedded OpenSSL component closure, complete
notice inventory and target runtime terms are unresolved; the current
`pubspec.yaml` selects no `sqlite3` dependency.

If Kotoha revisits SQLCipher, do not ship vendor-prebuilt binaries: build the exact
supported ABIs from review-pinned source and configuration, verify pinned source
bytes before extraction (and detached signatures only against independently
justified signer fingerprints), and retain source hashes, toolchain/build inputs,
final hashes and a complete member/link-map record, including OpenSSL. Inventory
complete licenses, notices and platform-runtime terms under
`dependency_policy.json`, with required notices user-accessible. An upstream SBOM
or attestation may corroborate but does not replace exact source-to-binary
provenance.

The current selected direction is a Kotoha-owned encrypted draft envelope using
OS-provided crypto and a protected data key. Development builds enable explicit
encrypted save where a supported protected-key store is selected and available
(Windows DPAPI/CNG, Apple Keychain+CommonCrypto, Android Keystore), restored at
startup; where no store is available saving is unavailable and fails closed.
There is no plaintext draft persistence and no plaintext fallback. Plaintext
export/copy stays a separate user-initiated action. The Windows CNG provider,
explicit DPAPI key initializer, opaque-byte file backend and key lifecycle are
wired in development builds on the tested revisions (see dated evidence below);
distribution and release remain gated by the items above (Keychain
creation under distribution signing, complete native
license/provenance closure, physical-device/runtime proofs), and
development-build wiring does not close those gates.

**Windows and Android.** Both jobs passed in CI run `49001993202`, attempt 1,
SHA `99735bdcd4929adb7e56326e2b0c0380f43d0448` (source `5d67b7f`, status
`vcs-read/68c53327804a4f9c82e9c69c45195f94`). These are job results only.

- Windows `150722121224`: every stage passed, including `dpapi_test`,
  `key_initializer_test`, `draft_file_backend_test`,
  `draft_and_backup_crypto_test`, packaging and transfer
  (`vcs-read/0bac5aae9e39447ebd0d2fe60f2ba5ba`). This re-confirms the DPAPI/CNG
  save/reopen, missing-key, contention and recovery cases on that dated
  revision; that result alone was not a distribution/release approval. Under
  current policy, development builds enable explicit encrypted save where a
  supported store is available (fail-closed otherwise), while
  distribution/release remains gated as above.
- Android `150722121217`: both emulator instrumentation stages passed
  (`vcs-read/7631632fc0654b3aa8608931e537789e`), with the protected-key suite
  5/5 and no skips (`vcs-read/47d1fd914bfc4a6cbb877855b0e9a54f`). This does not
  establish physical-device behavior or hardware backing.

**Apple.** The same run's iOS native summary lists all 17 cases passed,
including the six Keychain cases (`vcs-read/d0c8c3e597ba4556b1bcebcc8d028653`),
and the iOS simulator and language-field XCUI jobs passed. This remains
Simulator evidence only; it does not establish physical-device behavior, and
distribution/release remains gated as above.

The macOS Keychain summary still reports
`create_item_status_category=missing_entitlement`: six success-dependent cases
were skipped and four absence/configuration/error cases passed
(`vcs-read/4aba610591894ebdba9ae67441e4be5f`). The macOS stage summary shows
the native export UI test skipped and the VoiceOver probe stage successful
(`vcs-read/19a27d1040a74b4b80db48bb5997c4e2`); command success does not mean
Keychain operations succeeded. These results validate only the runner-limited
skip policy, not successful macOS Keychain semantics.

No Keychain creation under distribution signing, complete native
license/provenance closure, physical-device/runtime proofs,
or consumer acceptance is established; distribution/release remains gated and
unclosed on those items, and development-build wiring does not close them.
Production Keychain semantics under distribution signing are unchanged.
