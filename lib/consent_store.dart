/// In-memory consent records scoped to a reviewed model id, a purpose, a
/// receiving party, a capability range and the digests of reviewed terms,
/// plus classification and retirement of receipts
/// when declared conditions change.
///
/// These records are not engine authorization and do not verify origin,
/// authenticity, licensing or runtime capability. Nothing is persisted: every
/// record is explicit, revocable, and cleared with the in-memory review state.
/// Change classification is digest/declaration-level decision data for
/// presenting changed conditions (design §7.4); retirement recomputes that
/// comparison from the currently supplied declarations at mutation time, but
/// neither operation grants consent or performs I/O.
library;

import 'package:kotoha/model_terms_import.dart';

/// The purpose a receipt is scoped to; switching purpose requires a new
/// explicit receipt. These labels do not assert a capability or verified
/// runtime support.
enum ConsentPurpose { translation, ocr, asr, vad, speakerProfile, tts }

final RegExp _digestPattern = RegExp(r'^[a-f0-9]{64}$');
const String _rejectedValue = '<rejected>';

/// Delegates to the rule shared with reviewed model authorizations, so every
/// scope model id is also a valid authorization model id.
String _requireId(String value, String name) => requireLowercaseId(value, name);

String _requireDigest(String value, String name) {
  if (!_digestPattern.hasMatch(value)) {
    throw ArgumentError.value(_rejectedValue, name, 'invalid sha-256 digest');
  }
  return value;
}

DateTime _requireGrantedAt(DateTime? value) {
  if (value == null) throw ArgumentError('grantedAt is required');
  return value;
}

Set<String> _requireCapabilities(Set<String> value) {
  // Validate and copy in one pass so a caller-owned Set cannot return
  // different contents when it is iterated again.
  final capabilities = <String>{};
  for (final id in value) {
    capabilities.add(_requireId(id, 'capabilityId'));
  }
  if (capabilities.isEmpty) {
    throw ArgumentError('capabilityIds must not be empty');
  }
  return Set<String>.unmodifiable(capabilities);
}

/// Immutable range of capabilities a receipt covers for one model.
final class ConsentScope {
  ConsentScope({required String modelId, required Set<String> capabilityIds})
    : modelId = _requireId(modelId, 'modelId'),
      capabilityIds = _requireCapabilities(capabilityIds);

  final String modelId;
  final Set<String> capabilityIds;

  /// Exact id match only; an unknown or differently cased id is not covered.
  bool covers(String capabilityId) => capabilityIds.contains(capabilityId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConsentScope &&
          other.modelId == modelId &&
          other.capabilityIds.length == capabilityIds.length &&
          other.capabilityIds.containsAll(capabilityIds));

  @override
  int get hashCode {
    final ids = capabilityIds.toList()..sort();
    return Object.hash(modelId, Object.hashAll(ids));
  }
}

/// An explicit consent record bound to one receiving party. Equality covers
/// every field, including [partyId] and [revoked]; [revoke] returns a copy
/// and never mutates an existing record.
final class ConsentReceipt {
  ConsentReceipt({
    required String id,
    required String manifestDigest,
    required String termsDigest,
    required this.purpose,
    required this.scope,
    required String partyId,
    DateTime? grantedAt,
    this.revoked = false,
  }) : id = _requireId(id, 'id'),
       manifestDigest = _requireDigest(manifestDigest, 'manifestDigest'),
       termsDigest = _requireDigest(termsDigest, 'termsDigest'),
       partyId = _requireId(partyId, 'partyId'),
       grantedAt = _requireGrantedAt(grantedAt);

  final String id;
  final String manifestDigest;
  final String termsDigest;
  final ConsentPurpose purpose;

  /// Immutable scope snapshot: a caller-owned capability set cannot later
  /// widen or move the coverage of a granted receipt.
  final ConsentScope scope;

  /// Normalized receiving party this receipt authorizes. Exact match only;
  /// a receipt never covers another party even when every other binding
  /// matches. Uses the same stable lowercase-id rule as destinations.
  final String partyId;
  final DateTime grantedAt;
  final bool revoked;

  /// Whether this non-revoked receipt was granted by caller-supplied [now].
  /// Receipts do not expire; this records grant-time validity only and is not
  /// engine authorization.
  bool isGrantedBy(DateTime now) => !revoked && !grantedAt.isAfter(now);

  ConsentReceipt revoke() => ConsentReceipt(
    id: id,
    manifestDigest: manifestDigest,
    termsDigest: termsDigest,
    purpose: purpose,
    scope: scope,
    partyId: partyId,
    grantedAt: grantedAt,
    revoked: true,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConsentReceipt &&
          other.id == id &&
          other.manifestDigest == manifestDigest &&
          other.termsDigest == termsDigest &&
          other.purpose == purpose &&
          other.scope == scope &&
          other.partyId == partyId &&
          other.grantedAt == grantedAt &&
          other.revoked == revoked);

  @override
  int get hashCode => Object.hash(
    id,
    manifestDigest,
    termsDigest,
    purpose,
    scope,
    partyId,
    grantedAt,
    revoked,
  );
}

/// One declared condition bound by a [ConsentReceipt] that can change.
enum ConsentBindingChange { manifest, terms, purpose, model, capability, party }

/// Decision data from comparing a prior receipt with current declarations.
///
/// This is digest/declaration-level data for presenting affected conditions
/// and deciding whether fresh explicit consent is needed. It grants no
/// consent, authorizes no engine use, verifies no origin or licence, and has no
/// UI, I/O or persistence. Empty [changedBindings] means every compared
/// binding matched; it is not a claim that the model is safe, available or
/// licensed. The final, privately constructed type is presentation-only: it
/// carries no mutation authority and is never consulted at the store's
/// mutation boundary.
final class ConsentChangeReport {
  ConsentChangeReport._(Set<ConsentBindingChange> changed)
    : changedBindings = Set<ConsentBindingChange>.unmodifiable(changed);

  /// Each changed binding, reported separately; empty when none changed.
  final Set<ConsentBindingChange> changedBindings;

  bool get manifestChanged =>
      changedBindings.contains(ConsentBindingChange.manifest);

  bool get termsChanged => changedBindings.contains(ConsentBindingChange.terms);

  bool get purposeChanged =>
      changedBindings.contains(ConsentBindingChange.purpose);

  bool get modelChanged => changedBindings.contains(ConsentBindingChange.model);

  /// True when the current capability is outside the prior receipt's scope.
  bool get capabilityChanged =>
      changedBindings.contains(ConsentBindingChange.capability);

  /// True when the current receiving party differs from the prior receipt's
  /// bound party.
  bool get partyChanged => changedBindings.contains(ConsentBindingChange.party);

  /// Whether changed conditions must be presented and confirmation obtained
  /// before continuing. A single changed binding is enough; an empty report
  /// never extends the receipt to other conditions.
  bool get requiresNewConsent => changedBindings.isNotEmpty;
}

/// Compares [priorReceipt] with the current declared bindings (design §7.4).
///
/// [manifestDigest], [termsDigest], [modelId], [capabilityId] and [partyId]
/// are the current declared values, [purpose] the declared purpose.
/// Capability change means the current capability is not covered by the prior
/// scope; party change means the current party differs from the prior
/// receipt's bound party. Neither says anything about route support or
/// licensing. Malformed declarations and a revoked [priorReceipt] throw
/// [ArgumentError], which callers must treat as requiring fresh consent: no
/// report that could be read as "no change" is produced. [priorReceipt] is
/// final and snapshots its scope at construction, so caller-owned collections
/// and subclasses cannot change the compared bindings. Receipts, stores and
/// engine state are not touched.
ConsentChangeReport classifyConsentChange({
  required ConsentReceipt priorReceipt,
  required String manifestDigest,
  required String termsDigest,
  required ConsentPurpose purpose,
  required String modelId,
  required String capabilityId,
  required String partyId,
}) {
  if (priorReceipt.revoked) {
    throw ArgumentError.value(
      priorReceipt,
      'priorReceipt',
      'revoked receipt requires new consent',
    );
  }
  final currentManifestDigest = _requireDigest(
    manifestDigest,
    'manifestDigest',
  );
  final currentTermsDigest = _requireDigest(termsDigest, 'termsDigest');
  final currentModelId = _requireId(modelId, 'modelId');
  final currentCapabilityId = _requireId(capabilityId, 'capabilityId');
  final currentPartyId = _requireId(partyId, 'partyId');

  final changed = <ConsentBindingChange>{};
  if (priorReceipt.manifestDigest != currentManifestDigest) {
    changed.add(ConsentBindingChange.manifest);
  }
  if (priorReceipt.termsDigest != currentTermsDigest) {
    changed.add(ConsentBindingChange.terms);
  }
  if (priorReceipt.purpose != purpose) {
    changed.add(ConsentBindingChange.purpose);
  }
  if (priorReceipt.scope.modelId != currentModelId) {
    changed.add(ConsentBindingChange.model);
  }
  if (!priorReceipt.scope.covers(currentCapabilityId)) {
    changed.add(ConsentBindingChange.capability);
  }
  if (priorReceipt.partyId != currentPartyId) {
    changed.add(ConsentBindingChange.party);
  }
  return ConsentChangeReport._(changed);
}

/// Unforgeable binding to one currently active consent grant.
///
/// Created only by a [ConsentStore] factory/lookup for a currently stored
/// exact non-revoked receipt. It retains the issuing store, the exact stored
/// receipt and an opaque unique token whose lifetime follows the live consent
/// record. [isCurrent] compares the current exact stored receipt and token
/// identity, so a revoked, superseded, retired or cleared grant never revives
/// when the same receipt value is granted again. The final class prevents
/// external forging or overriding of the liveness check.
final class ConsentGrantBinding {
  ConsentGrantBinding._(this._store, this._receipt, this._token);

  final ConsentStore _store;
  final ConsentReceipt _receipt;
  final Object _token;

  /// The exact stored receipt this binding was issued for.
  ConsentReceipt get receipt => _receipt;

  /// Whether the issuing store still holds the exact receipt with the same
  /// grant token. False after revoke, supersession, changed-condition
  /// retirement, replacement under the same id, or clear.
  bool get isCurrent => _store._bindingIsCurrent(this);
}

/// Purely in-memory consent records with explicit revocation. No I/O, no
/// engine authorization and no persistence: all queries fail closed.
/// This concrete store is final so broker lookups cannot be replaced by
/// external implementations that synthesize a receipt.
final class ConsentStore {
  final Map<String, ConsentReceipt> _records = <String, ConsentReceipt>{};

  /// Opaque unique token for each currently active grant, keyed by receipt
  /// id. Token lifetime follows live consent records: every grant assigns a
  /// fresh token even for the same receipt value/id, and revoke,
  /// supersession, changed-condition retirement and clear remove tokens so
  /// old bindings never revive. Unrelated records keep their own tokens.
  final Map<String, Object> _grantTokens = <String, Object>{};

  /// Stores or replaces by [receipt.id] when [receipt] was granted by
  /// caller-supplied [now]. Receipts are final and snapshot their scope, so
  /// later caller changes cannot alter a granted binding. Another active
  /// receipt with the same purpose, scope, party and digests is superseded
  /// (marked revoked), so at most one active record exists for that binding.
  /// Each grant establishes a fresh opaque identity even for the same receipt
  /// value and id, invalidating earlier [ConsentGrantBinding] instances. A
  /// revoked [receipt] is rejected: use [revoke] to withdraw consent. A
  /// receipt with `grantedAt` after [now] is rejected before any mutation,
  /// so the existing active receipt and its binding stay current; equality
  /// at [now] is accepted.
  void grant(ConsentReceipt receipt, {required DateTime now}) {
    if (receipt.revoked) {
      throw ArgumentError.value(
        receipt,
        'receipt',
        'cannot grant an already-revoked receipt',
      );
    }
    if (receipt.grantedAt.isAfter(now)) {
      throw ArgumentError.value(
        receipt,
        'receipt',
        'cannot grant a receipt with grantedAt after now',
      );
    }
    final superseded = _records.entries
        .where(
          (entry) =>
              entry.key != receipt.id &&
              !entry.value.revoked &&
              _sameBinding(entry.value, receipt),
        )
        .map((entry) => entry.key)
        .toList();
    for (final id in superseded) {
      _records[id] = _records[id]!.revoke();
      _grantTokens.remove(id);
    }
    _records[receipt.id] = receipt;
    _grantTokens[receipt.id] = Object();
  }

  /// Marks a stored active receipt revoked; false if unknown or already
  /// revoked.
  bool revoke(String receiptId) {
    final receipt = _records[receiptId];
    if (receipt == null || receipt.revoked) return false;
    _records[receiptId] = receipt.revoke();
    _grantTokens.remove(receiptId);
    return true;
  }

  /// Retires the stored receipt when the currently supplied declarations
  /// show changed manifest or terms in the same context as [binding]
  /// (design §7.4).
  ///
  /// [binding] must have been issued by this exact store via [bindingFor] or
  /// [activeBindingFor] and still be current (see
  /// [ConsentGrantBinding.isCurrent]). A stale binding (revoked, superseded,
  /// retired, replaced under the same id, cleared, or superseded by a
  /// same-value regrant with a fresh grant token) or a foreign binding issued
  /// by another store never mutates this store and returns false. The
  /// binding's stored receipt is the comparison baseline; the caller owns the
  /// freshness of the supplied current declarations.
  ///
  /// The current manifest, terms, purpose, model, capability and party values
  /// are reclassified against the binding's stored receipt at mutation time
  /// with the same rule as [classifyConsentChange], which remains
  /// presentation-only and is never consulted here. A stale report computed
  /// against older declarations therefore cannot retire a fresh grant: when
  /// the supplied declarations match the stored receipt nothing is retired.
  /// Revocation happens only when the recomputed comparison shows a manifest
  /// or terms change while the current purpose, model, capability and party
  /// still match the stored active record. A request for another capability,
  /// purpose, model or party never retires the stored receipt:
  /// [classifyConsentChange] still reports such a switch as requiring new
  /// consent, and [activeFor] already denies the new use, so callers must
  /// obtain fresh consent for the new context while the stored receipt keeps
  /// covering its original scope. A stale or foreign binding, currently
  /// matching declarations, or a bare context switch leaves existing consent
  /// intact. Malformed current declarations throw [ArgumentError] like
  /// [classifyConsentChange] and retire nothing, even for a stale or foreign
  /// binding, so callers must treat them as requiring fresh consent. This is
  /// record maintenance only: no consent is granted, and no engine, file or
  /// network operation occurs.
  bool revokeForChangedConditions({
    required ConsentGrantBinding binding,
    required String manifestDigest,
    required String termsDigest,
    required ConsentPurpose purpose,
    required String modelId,
    required String capabilityId,
    required String partyId,
  }) {
    // Reject malformed current declarations even when the binding is stale
    // or foreign; a no-op result must never stand in for validation.
    _requireDigest(manifestDigest, 'manifestDigest');
    _requireDigest(termsDigest, 'termsDigest');
    _requireId(modelId, 'modelId');
    _requireId(capabilityId, 'capabilityId');
    _requireId(partyId, 'partyId');

    // Only a binding issued by this exact store for the currently stored
    // exact receipt with the same grant token may retire. A same-value
    // regrant assigns a fresh token, so a value-equal stale binding never
    // matches; a foreign binding never matches even for the same receipt id.
    if (!identical(binding._store, this)) return false;
    if (!binding.isCurrent) return false;
    final stored = _records[binding._receipt.id];
    if (stored == null || stored.revoked || stored != binding._receipt) {
      return false;
    }
    final current = classifyConsentChange(
      priorReceipt: binding._receipt,
      manifestDigest: manifestDigest,
      termsDigest: termsDigest,
      purpose: purpose,
      modelId: modelId,
      capabilityId: capabilityId,
      partyId: partyId,
    );
    if (current.purposeChanged ||
        current.modelChanged ||
        current.capabilityChanged ||
        current.partyChanged) {
      return false;
    }
    if (!current.manifestChanged && !current.termsChanged) return false;
    _records[stored.id] = stored.revoke();
    _grantTokens.remove(stored.id);
    return true;
  }

  /// The unique non-revoked receipt matching the exact digests, purpose,
  /// model id, [capabilityId] scope and [partyId], else null. This is a
  /// record lookup, not a time-aware authorization decision: a future-dated
  /// receipt can be returned, so callers must also check
  /// [ConsentReceipt.isGrantedBy]. A receipt scoped to another model id or
  /// bound to another party is never coverage, and ambiguity fails closed.
  ConsentReceipt? activeFor(
    String manifestDigest,
    String termsDigest,
    ConsentPurpose purpose,
    String capabilityId,
    String modelId,
    String partyId,
  ) {
    final expectedModelId = _requireId(modelId, 'modelId');
    final expectedPartyId = _requireId(partyId, 'partyId');
    ConsentReceipt? match;
    for (final receipt in _records.values) {
      if (receipt.revoked ||
          receipt.manifestDigest != manifestDigest ||
          receipt.termsDigest != termsDigest ||
          receipt.purpose != purpose ||
          receipt.scope.modelId != expectedModelId ||
          !receipt.scope.covers(capabilityId) ||
          receipt.partyId != expectedPartyId) {
        continue;
      }
      if (match != null) return null;
      match = receipt;
    }
    return match;
  }

  /// Binding for [receipt] when it is the currently stored exact non-revoked
  /// record, else null. The returned binding shares the live grant token, so
  /// [ConsentGrantBinding.isCurrent] tracks later revoke, supersession,
  /// changed-condition retirement, replacement or clear. A revoked, unknown
  /// or mismatched receipt yields no binding.
  ConsentGrantBinding? bindingFor(ConsentReceipt receipt) {
    final stored = _records[receipt.id];
    if (stored == null || stored.revoked) return null;
    if (stored != receipt) return null;
    final token = _grantTokens[receipt.id];
    if (token == null) return null;
    return ConsentGrantBinding._(this, stored, token);
  }

  /// Binding for the unique non-revoked receipt matching the exact digests,
  /// purpose, model id, [capabilityId] scope and [partyId], else null.
  /// Ambiguity, unknown or revoked records yield no binding. This is a record
  /// lookup, not a time-aware authorization decision; callers must also check
  /// [ConsentReceipt.isGrantedBy].
  ConsentGrantBinding? activeBindingFor(
    String manifestDigest,
    String termsDigest,
    ConsentPurpose purpose,
    String capabilityId,
    String modelId,
    String partyId,
  ) {
    final receipt = activeFor(
      manifestDigest,
      termsDigest,
      purpose,
      capabilityId,
      modelId,
      partyId,
    );
    if (receipt == null) return null;
    return bindingFor(receipt);
  }

  /// Whether [binding] still names the exact stored receipt with the same
  /// grant token. Compares the current exact receipt value and token
  /// identity; a fresh grant for the same receipt value/id assigns a new
  /// token, so an old binding never becomes current again.
  bool _bindingIsCurrent(ConsentGrantBinding binding) {
    final stored = _records[binding._receipt.id];
    if (stored == null || stored.revoked) return false;
    if (stored != binding._receipt) return false;
    final token = _grantTokens[binding._receipt.id];
    if (token == null) return false;
    return identical(token, binding._token);
  }

  /// Whether one unique receipt matches [authorization] for [partyId] and has
  /// been granted by caller-supplied [now]. This is a consent-record query
  /// only: it is not permission to open files, invoke an engine, or establish
  /// runtime support. A receipt bound to another party is never coverage.
  bool isAuthorized(
    EphemeralModelAuthorization authorization,
    ConsentPurpose purpose,
    String capabilityId,
    String partyId, {
    required DateTime now,
  }) {
    final receipt = activeFor(
      authorization.manifestDigest,
      authorization.termsDigest,
      purpose,
      capabilityId,
      authorization.modelId,
      partyId,
    );
    return receipt?.isGrantedBy(now) ?? false;
  }

  /// Unmodifiable snapshot of all records, active and revoked.
  List<ConsentReceipt> get receipts =>
      List<ConsentReceipt>.unmodifiable(_records.values);

  /// Drops every record (e.g. when a review is declined or fails).
  void clear() {
    _records.clear();
    _grantTokens.clear();
  }

  static bool _sameBinding(ConsentReceipt a, ConsentReceipt b) =>
      a.manifestDigest == b.manifestDigest &&
      a.termsDigest == b.termsDigest &&
      a.purpose == b.purpose &&
      a.scope == b.scope &&
      a.partyId == b.partyId;
}
