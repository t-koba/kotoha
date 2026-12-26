import 'model_capabilities.dart';
import 'model_terms_import.dart';

/// Failures are reported without any path, provider name, digest or content
/// bytes.
enum ModelRegistryFailure {
  invalidBinding,
  duplicate,
  notInstalled,
  inUse,
  invalidLease,
}

/// Deliberately excludes paths, provider names, digests and content bytes.
class ModelRegistryException implements Exception {
  const ModelRegistryException(this.failure);

  final ModelRegistryFailure failure;

  @override
  String toString() => 'ModelRegistryException(${failure.name})';
}

/// An immutable digest binding created by [ModelRegistry.install] from an
/// already-accepted review.
///
/// These digests are not verified support, availability or quality claims.
/// Hashes prove identity only. The provenance tag distinguishes a configured
/// deployment key from a user-local record; neither authenticates a legal
/// publisher or approves license rights. Only a registry constructs
/// records; each declared file is copied into a plain record whose fields are
/// read once at install time, and those files are never opened here.
class InstalledModel {
  InstalledModel._(
    this.manifestDigest,
    this.termsDigest,
    this.modelId,
    this.provenance,
    this.signatureSha256,
    List<DeclaredModelFile> declaredFiles,
    DeclaredModelCapabilities declaredCapabilities,
  ) : declaredCapabilities = CapabilityResolver(declaredCapabilities)
          .capabilities,
      _declaredFiles = List<DeclaredModelFile>.unmodifiable(
        declaredFiles.map(
          (file) => DeclaredModelFile(
            path: file.path,
            role: file.role,
            sizeBytes: file.sizeBytes,
            sha256: file.sha256,
          ),
        ),
      );

  final String manifestDigest;
  final String termsDigest;
  final String modelId;
  final ModelPackageProvenance provenance;
  final String? signatureSha256;

  /// Manifest-declared capabilities frozen from the same authorization. These
  /// remain declarations, not verified support, availability or quality.
  final DeclaredModelCapabilities declaredCapabilities;

  final List<DeclaredModelFile> _declaredFiles;

  /// Declared non-terms files, in manifest order, as an unmodifiable list of
  /// plain records frozen at install time.
  List<DeclaredModelFile> get declaredFiles => _declaredFiles;
}

/// A reference to the exact installed content identity used by a job.
///
/// Created only by [ModelRegistry.pin], bound to its issuing registry and to
/// the manifest digest at pin time, independent of later switches.
final class ModelLease {
  ModelLease._(this._owner, this.manifestDigest, this._token);

  final ModelRegistry _owner;
  final Object _token;

  /// The exact content identity pinned at lease time.
  final String manifestDigest;
}

/// A pending native-deletion guard for one manifest digest.
///
/// Created only by [ModelRegistry.reserveRemoval], bound to its issuing
/// registry and to the manifest digest at reservation time. While pending,
/// [ModelRegistry.install], [ModelRegistry.activate] and [ModelRegistry.pin]
/// refuse that digest so a new lease cannot race the async native deletion.
/// [ModelRegistry.finalizeRemoval] clears the guard and forgets any inactive
/// installed binding; [ModelRegistry.abortRemoval] clears the guard leaving
/// registry state unchanged.
final class ModelRemovalReservation {
  ModelRemovalReservation._(this._owner, this.manifestDigest, this._token);

  final ModelRegistry _owner;
  final Object _token;

  /// The exact content identity reserved at reservation time.
  final String manifestDigest;
}

/// In-memory retention and switching of digest bindings from accepted reviews.
///
/// Installing, activating, pinning and removing only change this registry's
/// volatile state: no file is read or deleted, no engine is invoked, no
/// network or persistence is used, and no runtime is authorized. A switch
/// target is acceptable only because it was already installed through its own
/// accepted review; no new verification happens here. The previously active
/// binding stays installed so jobs and comparisons can be re-run. This final
/// boundary keeps the lease and removal invariants from being overridden.
final class ModelRegistry {
  static final RegExp _digestPattern = RegExp(r'^[a-f0-9]{64}$');

  final Map<String, InstalledModel> _installed = <String, InstalledModel>{};
  final Map<String, Set<Object>> _leases = <String, Set<Object>>{};
  final Map<String, Object> _removalReservations = <String, Object>{};
  String? _activeId;
  ModelLease? _unreleased;

  /// Native ownership was not released. The process must end before reuse.
  bool get releaseFailed => _unreleased != null;

  void retainFailedRelease(ModelLease lease) {
    if (!identical(lease._owner, this) ||
        _leases[lease.manifestDigest]?.contains(lease._token) != true) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    _unreleased ??= lease;
  }

  /// Installed manifest digests in deterministic (sorted) order.
  Iterable<String> get installedIds =>
      List<String>.unmodifiable(_installed.keys.toList()..sort());

  /// The active manifest digest, or null when nothing is active.
  String? get activeId => _activeId;

  /// Records an accepted review's digest binding without reading any content.
  ///
  /// Both digests must be 64 lowercase hex characters. An existing manifest
  /// digest is never silently overwritten.
  void install(EphemeralModelAuthorization authorization) {
    final manifestDigest = authorization.manifestDigest;
    final termsDigest = authorization.termsDigest;
    if (!_digestPattern.hasMatch(manifestDigest) ||
        !_digestPattern.hasMatch(termsDigest)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidBinding);
    }
    if (_removalReservations.containsKey(manifestDigest)) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    if (_installed.containsKey(manifestDigest)) {
      throw const ModelRegistryException(ModelRegistryFailure.duplicate);
    }
    _installed[manifestDigest] = InstalledModel._(
      manifestDigest,
      termsDigest,
      authorization.modelId,
      authorization.provenance,
      authorization.signatureSha256,
      authorization.declaredFiles,
      authorization.capabilities,
    );
  }

  /// Returns the immutable binding for [id], or null if it is not installed.
  InstalledModel? lookup(String id) => _installed[id];

  /// Makes an already-installed binding active; the previous one remains
  /// installed for re-runs and comparison.
  void activate(String id) {
    if (_removalReservations.containsKey(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    if (!_installed.containsKey(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.notInstalled);
    }
    _activeId = id;
  }

  /// Pins the exact installed content for a job, independently of [activeId].
  ModelLease pin(String id) {
    if (releaseFailed || _removalReservations.containsKey(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    if (!_installed.containsKey(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.notInstalled);
    }
    final token = Object();
    (_leases[id] ??= <Object>{}).add(token);
    return ModelLease._(this, id, token);
  }

  /// Releases a pin issued by this registry. Double releases and foreign
  /// leases fail closed instead of changing any count.
  void release(ModelLease lease) {
    if (identical(lease, _unreleased) || !identical(lease._owner, this)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidLease);
    }
    final tokens = _leases[lease.manifestDigest];
    if (tokens == null || !tokens.remove(lease._token)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidLease);
    }
    if (tokens.isEmpty) _leases.remove(lease.manifestDigest);
  }

  /// Number of outstanding pins for [id].
  int leaseCount(String id) => _leases[id]?.length ?? 0;

  /// Clears the active binding without forgetting it, failing closed while
  /// a lease still references it. No content or runtime state is touched.
  void deactivate() {
    final id = _activeId;
    if (id == null) return;
    if (leaseCount(id) > 0) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    _activeId = null;
  }

  /// Refuses an operation on active or leased content, even if the caller
  /// manages copies whose digests have never been installed in this registry.
  void requireUnused(String id) {
    if (_removalReservations.containsKey(id) ||
        id == _activeId ||
        leaseCount(id) > 0) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
  }

  /// Reserves native deletion for [id] without changing any binding.
  ///
  /// Succeeds even when nothing is installed: a stored copy need not be
  /// installed. Refuses active or leased digests and an already-reserved
  /// digest. While pending, [install], [activate] and [pin] refuse the same
  /// digest so a new lease cannot race the async native deletion.
  ModelRemovalReservation reserveRemoval(String id) {
    if (!_digestPattern.hasMatch(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidBinding);
    }
    if (id == _activeId || leaseCount(id) > 0) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    if (_removalReservations.containsKey(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.inUse);
    }
    final token = Object();
    _removalReservations[id] = token;
    return ModelRemovalReservation._(this, id, token);
  }

  /// Finalizes a pending reservation after successful native deletion.
  ///
  /// Clears the guard and forgets any installed binding that is still
  /// inactive and unleased. Foreign or already-settled reservations fail
  /// closed without changing any binding.
  void finalizeRemoval(ModelRemovalReservation reservation) {
    if (!identical(reservation._owner, this)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidLease);
    }
    final pending = _removalReservations[reservation.manifestDigest];
    if (pending == null || !identical(pending, reservation._token)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidLease);
    }
    _removalReservations.remove(reservation.manifestDigest);
    final id = reservation.manifestDigest;
    if (_installed.containsKey(id) && id != _activeId && leaseCount(id) == 0) {
      _installed.remove(id);
    }
  }

  /// Aborts a pending reservation after a failed native deletion.
  ///
  /// Clears the guard with registry state otherwise unchanged: any installed
  /// binding stays installed. Foreign or already-settled reservations fail
  /// closed.
  void abortRemoval(ModelRemovalReservation reservation) {
    if (!identical(reservation._owner, this)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidLease);
    }
    final pending = _removalReservations[reservation.manifestDigest];
    if (pending == null || !identical(pending, reservation._token)) {
      throw const ModelRegistryException(ModelRegistryFailure.invalidLease);
    }
    _removalReservations.remove(reservation.manifestDigest);
  }

  /// Forgets an unused binding. No content is deleted here.
  void remove(String id) {
    if (!_installed.containsKey(id)) {
      throw const ModelRegistryException(ModelRegistryFailure.notInstalled);
    }
    requireUnused(id);
    _installed.remove(id);
  }
}
