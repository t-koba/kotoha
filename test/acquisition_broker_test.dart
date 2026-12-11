import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/acquisition_broker.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/synthetic_model_package.dart';

late final EphemeralModelAuthorization _reviewed;
String get _manifestDigest => _reviewed.manifestDigest;
String get _termsDigest => _reviewed.termsDigest;

const String _otherDigest =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
const String _modelId = 'synthetic-model';
const String _otherModelId = 'other-model';
const String _capabilityId = 'translation.text';
const String _destinationId = 'cloud.example';
const String _filePath = 'model/weights.bin';

final DateTime _requestedAt = DateTime.utc(2026, 1, 1);
final DateTime _expiresAt = _requestedAt.add(const Duration(minutes: 5));
final DateTime _now = _requestedAt.add(const Duration(seconds: 1));

AcquisitionRequest _request({
  EphemeralModelAuthorization? binding,
  String? manifestDigest,
  String? termsDigest,
  ConsentPurpose purpose = ConsentPurpose.translation,
  String capabilityId = _capabilityId,
  String destinationId = _destinationId,
  Set<String>? filePaths,
  DateTime? requestedAt,
  DateTime? expiresAt,
}) => AcquisitionRequest(
  manifestDigest: manifestDigest ?? (binding ?? _reviewed).manifestDigest,
  termsDigest: termsDigest ?? (binding ?? _reviewed).termsDigest,
  purpose: purpose,
  capabilityId: capabilityId,
  destinationId: destinationId,
  filePaths: filePaths ?? <String>{_filePath},
  requestedAt: requestedAt ?? _requestedAt,
  expiresAt: expiresAt ?? _expiresAt,
);

ConsentScope _scope([Set<String>? capabilityIds, String modelId = _modelId]) =>
    ConsentScope(
      modelId: modelId,
      capabilityIds: capabilityIds ?? <String>{_capabilityId},
    );

ConsentReceipt _receipt({
  EphemeralModelAuthorization? binding,
  String id = 'receipt-1',
  String? manifestDigest,
  String? termsDigest,
  ConsentPurpose purpose = ConsentPurpose.translation,
  String? modelId,
  Set<String>? capabilityIds,
  String? partyId,
  DateTime? grantedAt,
  bool revoked = false,
}) => ConsentReceipt(
  id: id,
  manifestDigest: manifestDigest ?? (binding ?? _reviewed).manifestDigest,
  termsDigest: termsDigest ?? (binding ?? _reviewed).termsDigest,
  purpose: purpose,
  scope: _scope(capabilityIds, modelId ?? (binding ?? _reviewed).modelId),
  partyId: partyId ?? _destinationId,
  grantedAt: grantedAt ?? _requestedAt,
  revoked: revoked,
);

AcquisitionBroker _broker() =>
    AcquisitionBroker(allowedDestinations: <String>{_destinationId});

ConsentStore _consented() =>
    ConsentStore()..grant(_receipt(), now: _requestedAt);

void expectRefusal(
  AcquisitionFailure failure, {
  AcquisitionBroker? broker,
  required AcquisitionRequest request,
  required EphemeralModelAuthorization authorization,
  required ConsentStore consents,
  required DateTime now,
}) {
  expect(
    () => (broker ?? _broker()).authorize(
      request: request,
      authorization: authorization,
      consents: consents,
      now: now,
    ),
    throwsA(
      isA<AcquisitionException>()
          .having((e) => e.failure, 'failure', failure)
          .having((e) => e.operation, 'operation', 'authorize'),
    ),
  );
}

// That this module performs no transfer, network, I/O or engine call cannot be
// probed in pure Dart; it is enforced structurally: lib/acquisition_broker.dart
// imports only the consent and model-terms contracts. These tests exercise the
// authorization decision and its fail-closed ordering (design §4.1, §18).
void main() {
  setUpAll(() async {
    _reviewed = await acceptSyntheticModel(
      modelId: _modelId,
      weightsPath: _filePath,
    );
  });

  test('validation errors do not echo rejected caller content', () {
    const rejected = '/private/user/secret\u202E';
    String errorFrom(void Function() body) {
      try {
        body();
      } on ArgumentError catch (error) {
        return error.toString();
      }
      throw StateError('expected ArgumentError');
    }

    void expectSafe(String error, String field, String reason) {
      expect(error, contains(field));
      expect(error, contains(reason));
      expect(error, contains('<rejected>'));
      expect(error, isNot(contains(rejected)));
    }

    expectSafe(
      errorFrom(() => _request(capabilityId: rejected)),
      'capabilityId',
      'invalid lowercase id',
    );
    expectSafe(
      errorFrom(() => _request(destinationId: rejected)),
      'destinationId',
      'invalid lowercase id',
    );
    expectSafe(
      errorFrom(() => _request(manifestDigest: rejected)),
      'manifestDigest',
      'invalid sha-256 digest',
    );
    expectSafe(
      errorFrom(() => _request(termsDigest: rejected)),
      'termsDigest',
      'invalid sha-256 digest',
    );
  });

  test(
    'allowed request returns a time-limited permission echoing the request',
    () {
      final permission = _broker().authorize(
        request: _request(),
        authorization: _reviewed,
        consents: _consented(),
        now: _now,
      );

      expect(permission.manifestDigest, _manifestDigest);
      expect(permission.termsDigest, _termsDigest);
      expect(permission.purpose, ConsentPurpose.translation);
      expect(permission.capabilityId, _capabilityId);
      expect(permission.destinationId, _destinationId);
      expect(permission.filePaths, <String>{_filePath});
      expect(permission.grantedAt, _now);
      expect(permission.expiresAt, _expiresAt);
      expect(permission.isActiveAt(_now), isTrue);
      expect(permission.isActiveAt(_expiresAt), isFalse);
      expect(
        permission.isActiveAt(_now.subtract(const Duration(seconds: 1))),
        isFalse,
      );
      expect(
        () => permission.filePaths.add('model/extra.bin'),
        throwsUnsupportedError,
      );
    },
  );

  test('expired at and after the deadline', () {
    for (final now in <DateTime>[
      _expiresAt,
      _expiresAt.add(const Duration(milliseconds: 1)),
    ]) {
      expectRefusal(
        AcquisitionFailure.expired,
        request: _request(),
        authorization: _reviewed,
        consents: _consented(),
        now: now,
      );
    }
  });

  test('a request dated after now is refused with no permission', () {
    AcquisitionPermission? permission;
    try {
      permission = _broker().authorize(
        request: _request(requestedAt: _now.add(const Duration(minutes: 1))),
        authorization: _reviewed,
        consents: _consented(),
        now: _now,
      );
      fail('expected a refusal');
    } on AcquisitionException catch (e) {
      expect(e.failure, AcquisitionFailure.notYetValid);
      expect(e.operation, 'authorize');
      expect(e.toString(), 'AcquisitionException(notYetValid: authorize)');
    }
    expect(permission, isNull);
  });

  test('a consent granted after now is refused with no permission', () {
    final consents = ConsentStore()
      ..grant(
        _receipt(grantedAt: _now.add(const Duration(minutes: 1))),
        now: _now.add(const Duration(minutes: 1)),
      );
    AcquisitionPermission? permission;
    try {
      permission = _broker().authorize(
        request: _request(),
        authorization: _reviewed,
        consents: consents,
        now: _now,
      );
      fail('expected a refusal');
    } on AcquisitionException catch (e) {
      expect(e.failure, AcquisitionFailure.notYetValid);
      expect(e.operation, 'authorize');
      expect(e.toString(), 'AcquisitionException(notYetValid: authorize)');
    }
    expect(permission, isNull);
  });

  test('requestedAt and grantedAt equal to now remain valid', () {
    final permission = _broker().authorize(
      request: _request(requestedAt: _now),
      authorization: _reviewed,
      consents: ConsentStore()..grant(_receipt(grantedAt: _now), now: _now),
      now: _now,
    );

    expect(permission.grantedAt, _now);
    expect(permission.expiresAt, _expiresAt);
    expect(permission.isActiveAt(_now), isTrue);
    expect(
      permission.isActiveAt(_now.subtract(const Duration(microseconds: 1))),
      isFalse,
    );
  });

  test('inverted lifetime is refused before expiry or identity checks', () {
    for (final expiresAt in <DateTime>[
      _requestedAt,
      _requestedAt.subtract(const Duration(seconds: 1)),
    ]) {
      expectRefusal(
        AcquisitionFailure.invertedLifetime,
        request: _request(expiresAt: expiresAt),
        authorization: _reviewed,
        consents: _consented(),
        now: _now,
      );
    }
  });

  test('either mismatched digest is refused', () {
    expectRefusal(
      AcquisitionFailure.identityMismatch,
      request: _request(manifestDigest: _otherDigest),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
    expectRefusal(
      AcquisitionFailure.identityMismatch,
      request: _request(termsDigest: _otherDigest),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
  });

  test('destination outside the configured allow-list is refused', () {
    expectRefusal(
      AcquisitionFailure.destinationNotAllowed,
      request: _request(destinationId: 'other.example'),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
  });

  test('empty file set is refused at authorization, not construction', () {
    final request = _request(filePaths: <String>{});
    expect(request.filePaths, isEmpty);
    expectRefusal(
      AcquisitionFailure.emptyFileSet,
      request: request,
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
  });

  test('a file outside the declared set is refused', () {
    expectRefusal(
      AcquisitionFailure.undeclaredFile,
      request: _request(filePaths: <String>{_filePath, 'model/extra.bin'}),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
  });

  test('no receipt or consent for another purpose is refused', () {
    expectRefusal(
      AcquisitionFailure.noActiveConsent,
      request: _request(),
      authorization: _reviewed,
      consents: ConsentStore(),
      now: _now,
    );
    expectRefusal(
      AcquisitionFailure.noActiveConsent,
      request: _request(purpose: ConsentPurpose.ocr),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
  });

  test('undeclared capability is refused despite an exact active receipt', () {
    final request = _request(capabilityId: 'ocr.text');
    final consents = ConsentStore()
      ..grant(_receipt(capabilityIds: <String>{'ocr.text'}), now: _requestedAt);

    expect(
      consents.activeFor(
        request.manifestDigest,
        request.termsDigest,
        request.purpose,
        request.capabilityId,
        _modelId,
        request.destinationId,
      ),
      isNotNull,
    );
    expectRefusal(
      AcquisitionFailure.undeclaredCapability,
      request: request,
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
  });

  test(
    'a receipt for another model is refused even with matching bindings',
    () {
      expectRefusal(
        AcquisitionFailure.noActiveConsent,
        request: _request(),
        authorization: _reviewed,
        consents: ConsentStore()
          ..grant(
            _receipt(id: 'other-model-receipt', modelId: _otherModelId),
            now: _requestedAt,
          ),
        now: _now,
      );
    },
  );

  test('the exact reviewed model id authorizes the broker', () async {
    const reviewedId = 'reviewed.acquisition-1';
    final authorization = await acceptSyntheticModel(
      modelId: reviewedId,
      weightsPath: _filePath,
    );
    final permission = _broker().authorize(
      request: _request(binding: authorization),
      authorization: authorization,
      consents: ConsentStore()
        ..grant(
          _receipt(binding: authorization, modelId: reviewedId),
          now: _requestedAt,
        ),
      now: _now,
    );

    expect(permission.manifestDigest, authorization.manifestDigest);
    expect(permission.isActiveAt(_now), isTrue);
  });

  test('a granted then revoked receipt no longer authorizes', () {
    final consents = ConsentStore()..grant(_receipt(), now: _requestedAt);
    expect(consents.revoke('receipt-1'), isTrue);
    expectRefusal(
      AcquisitionFailure.noActiveConsent,
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
  });

  test('two active receipts matching one binding fail closed', () {
    final consents = ConsentStore()
      ..grant(_receipt(), now: _requestedAt)
      // Distinct scopes avoid superseding: both still cover translation.text.
      ..grant(
        _receipt(
          id: 'receipt-2',
          capabilityIds: <String>{_capabilityId, 'translation.extra'},
        ),
        now: _requestedAt,
      );
    expect(
      consents.activeFor(
        _manifestDigest,
        _termsDigest,
        ConsentPurpose.translation,
        _capabilityId,
        _modelId,
        _destinationId,
      ),
      isNull,
    );
    expectRefusal(
      AcquisitionFailure.noActiveConsent,
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
  });

  test('default broker with an empty allow-list refuses every request', () {
    expectRefusal(
      AcquisitionFailure.destinationNotAllowed,
      broker: AcquisitionBroker(),
      request: _request(),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
  });

  test('exception names only the failure and operation labels', () {
    const sentinelDestination = 'sentinel-destination';
    const sentinelCapability = 'sentinel.capability';
    const sentinelPath = 'sentinel/secret/path.bin';
    try {
      _broker().authorize(
        request: _request(
          destinationId: sentinelDestination,
          capabilityId: sentinelCapability,
          filePaths: <String>{sentinelPath},
        ),
        authorization: _reviewed,
        consents: ConsentStore(),
        now: _now,
      );
      fail('expected a refusal');
    } on AcquisitionException catch (e) {
      expect(e.failure, AcquisitionFailure.destinationNotAllowed);
      expect(e.operation, 'authorize');
      expect(
        e.toString(),
        'AcquisitionException(destinationNotAllowed: authorize)',
      );
      for (final sentinel in <String>[
        _manifestDigest,
        _termsDigest,
        sentinelDestination,
        sentinelCapability,
        sentinelPath,
        ConsentPurpose.translation.name,
      ]) {
        expect(e.toString(), isNot(contains(sentinel)));
        expect(e.failure.name, isNot(contains(sentinel)));
        expect(e.operation, isNot(contains(sentinel)));
      }
    }
  });

  test('request construction validates ids and digests', () {
    expect(
      () => _request(capabilityId: 'Translation.text'),
      throwsArgumentError,
    );
    expect(() => _request(capabilityId: '-translation'), throwsArgumentError);
    expect(() => _request(destinationId: 'Cloud.example'), throwsArgumentError);
    expect(() => _request(destinationId: ''), throwsArgumentError);
    expect(() => _request(manifestDigest: 'abc'), throwsArgumentError);
    expect(
      () => _request(termsDigest: _termsDigest.toUpperCase()),
      throwsArgumentError,
    );
  });

  test('allow-list is frozen against caller and getter mutation', () {
    final allowed = <String>{_destinationId};
    final broker = AcquisitionBroker(allowedDestinations: allowed);
    allowed.add('other.example');

    expectRefusal(
      AcquisitionFailure.destinationNotAllowed,
      broker: broker,
      request: _request(destinationId: 'other.example'),
      authorization: _reviewed,
      consents: _consented(),
      now: _now,
    );
    expect(
      () => broker.allowedDestinations.add('other.example'),
      throwsUnsupportedError,
    );
  });

  test('a malformed allow-list fails closed instead of authorizing', () {
    final broker = AcquisitionBroker(
      allowedDestinations: <String>{'Cloud.example'},
    );
    expect(
      () => broker.authorize(
        request: _request(),
        authorization: _reviewed,
        consents: _consented(),
        now: _now,
      ),
      throwsArgumentError,
    );
  });

  test('permission is active before and retires after revocation', () {
    final consents = _consented();
    final permission = _broker().authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );

    expect(permission.isActiveAt(_now), isTrue);
    expect(consents.revoke('receipt-1'), isTrue);
    expect(permission.isActiveAt(_now), isFalse);
    expect(
      permission.isActiveAt(_now.add(const Duration(seconds: 1))),
      isFalse,
    );
  });

  test('permission retires when the issuing receipt is superseded', () {
    final consents = _consented();
    final permission = _broker().authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );

    expect(permission.isActiveAt(_now), isTrue);
    consents.grant(_receipt(id: 'receipt-2'), now: _requestedAt);
    final current = consents.activeFor(
      _manifestDigest,
      _termsDigest,
      ConsentPurpose.translation,
      _capabilityId,
      _modelId,
      _destinationId,
    );
    expect(current?.id, 'receipt-2');
    expect(permission.isActiveAt(_now), isFalse);
  });

  test('permission retires when its receipt is replaced under the same id', () {
    final consents = _consented();
    final permission = _broker().authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );

    expect(permission.isActiveAt(_now), isTrue);
    consents.grant(
      _receipt(grantedAt: _now.subtract(const Duration(seconds: 2))),
      now: _now.subtract(const Duration(seconds: 2)),
    );
    final current = consents.activeFor(
      _manifestDigest,
      _termsDigest,
      ConsentPurpose.translation,
      _capabilityId,
      _modelId,
      _destinationId,
    );
    expect(current?.id, 'receipt-1');
    expect(current?.isGrantedBy(_now), isTrue);
    expect(permission.isActiveAt(_now), isFalse);
  });

  test('permission retires when the store is cleared', () {
    final consents = _consented();
    final permission = _broker().authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );

    expect(permission.isActiveAt(_now), isTrue);
    consents.clear();
    expect(permission.isActiveAt(_now), isFalse);
  });

  test('permission retires when changed conditions revoke the receipt', () {
    final receipt = _receipt();
    final consents = ConsentStore()..grant(receipt, now: receipt.grantedAt);
    final permission = _broker().authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );

    expect(permission.isActiveAt(_now), isTrue);
    expect(
      classifyConsentChange(
        priorReceipt: receipt,
        manifestDigest: _otherDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: _capabilityId,
        partyId: _destinationId,
      ).requiresNewConsent,
      isTrue,
    );
    final grant = consents.bindingFor(receipt)!;
    expect(
      consents.revokeForChangedConditions(
        binding: grant,
        manifestDigest: _otherDigest,
        termsDigest: _termsDigest,
        purpose: ConsentPurpose.translation,
        modelId: _modelId,
        capabilityId: _capabilityId,
        partyId: _destinationId,
      ),
      isTrue,
    );
    expect(permission.isActiveAt(_now), isFalse);
  });
  test(
    'a receipt for another party is refused despite an allowed destination',
    () {
      expectRefusal(
        AcquisitionFailure.noActiveConsent,
        request: _request(),
        authorization: _reviewed,
        consents: ConsentStore()
          ..grant(
            _receipt(id: 'other-party-receipt', partyId: 'other.example'),
            now: _requestedAt,
          ),
        now: _now,
      );
    },
  );

  test('only the receipt bound to the requested destination authorizes', () {
    final consents = ConsentStore()
      ..grant(_receipt(id: 'receipt-1'), now: _requestedAt)
      ..grant(
        _receipt(id: 'receipt-2', partyId: 'other.example'),
        now: _requestedAt,
      );
    final broker = AcquisitionBroker(
      allowedDestinations: <String>{_destinationId, 'other.example'},
    );

    final permission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(permission.destinationId, _destinationId);
    expect(permission.isActiveAt(_now), isTrue);

    // The other party's receipt authorizes its own destination only.
    final otherPermission = broker.authorize(
      request: _request(destinationId: 'other.example'),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(otherPermission.destinationId, 'other.example');
    expect(otherPermission.isActiveAt(_now), isTrue);

    // Swapping receipts does not cross-authorize: each destination still
    // resolves to its own party-bound receipt.
    expect(
      consents
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            _capabilityId,
            _modelId,
            _destinationId,
          )
          ?.id,
      'receipt-1',
    );
    expect(
      consents
          .activeFor(
            _manifestDigest,
            _termsDigest,
            ConsentPurpose.translation,
            _capabilityId,
            _modelId,
            'other.example',
          )
          ?.id,
      'receipt-2',
    );
  });

  test(
    'a party switch preserves the grant while the new party fails closed',
    () {
      final receipt = _receipt();
      final consents = ConsentStore()..grant(receipt, now: receipt.grantedAt);
      final permission = _broker().authorize(
        request: _request(),
        authorization: _reviewed,
        consents: consents,
        now: _now,
      );

      expect(permission.isActiveAt(_now), isTrue);
      final report = classifyConsentChange(
        priorReceipt: receipt,
        manifestDigest: receipt.manifestDigest,
        termsDigest: receipt.termsDigest,
        purpose: receipt.purpose,
        modelId: receipt.scope.modelId,
        capabilityId: receipt.scope.capabilityIds.first,
        partyId: 'other.example',
      );
      expect(report.changedBindings, {ConsentBindingChange.party});
      expect(report.requiresNewConsent, isTrue);
      // The other party's request needs fresh consent but must not retire the
      // original receipt; activeFor already denies the new party.
      final grant = consents.bindingFor(receipt)!;
      expect(
        consents.revokeForChangedConditions(
          binding: grant,
          manifestDigest: receipt.manifestDigest,
          termsDigest: receipt.termsDigest,
          purpose: receipt.purpose,
          modelId: receipt.scope.modelId,
          capabilityId: receipt.scope.capabilityIds.first,
          partyId: 'other.example',
        ),
        isFalse,
      );
      expect(permission.isActiveAt(_now), isTrue);
      expect(
        consents.activeFor(
          receipt.manifestDigest,
          receipt.termsDigest,
          receipt.purpose,
          receipt.scope.capabilityIds.first,
          receipt.scope.modelId,
          'other.example',
        ),
        isNull,
      );
      expect(
        consents.activeFor(
          receipt.manifestDigest,
          receipt.termsDigest,
          receipt.purpose,
          receipt.scope.capabilityIds.first,
          receipt.scope.modelId,
          _destinationId,
        ),
        isNotNull,
      );
    },
  );
}
