import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/acquisition_broker.dart';
import 'package:kotoha/consent_store.dart';
import 'package:kotoha/model_terms_import.dart';

import 'support/synthetic_model_package.dart';

late final EphemeralModelAuthorization _reviewed;

const String _modelId = 'synthetic-model';
const String _capabilityId = 'translation.text';
const String _destinationId = 'cloud.example';
const String _otherDestinationId = 'other.example';
const String _filePath = 'model/weights.bin';

final DateTime _requestedAt = DateTime.utc(2026, 1, 1);
final DateTime _expiresAt = _requestedAt.add(const Duration(minutes: 5));
final DateTime _now = _requestedAt.add(const Duration(seconds: 1));

ConsentScope _scope([String partyModelId = _modelId]) =>
    ConsentScope(modelId: partyModelId, capabilityIds: <String>{_capabilityId});

ConsentReceipt _receipt({
  String id = 'receipt-1',
  String partyId = _destinationId,
  DateTime? grantedAt,
}) => ConsentReceipt(
  id: id,
  manifestDigest: _reviewed.manifestDigest,
  termsDigest: _reviewed.termsDigest,
  purpose: ConsentPurpose.translation,
  scope: _scope(),
  partyId: partyId,
  grantedAt: grantedAt ?? _requestedAt,
);

AcquisitionRequest _request({String destinationId = _destinationId}) =>
    AcquisitionRequest(
      manifestDigest: _reviewed.manifestDigest,
      termsDigest: _reviewed.termsDigest,
      purpose: ConsentPurpose.translation,
      capabilityId: _capabilityId,
      destinationId: destinationId,
      filePaths: <String>{_filePath},
      requestedAt: _requestedAt,
      expiresAt: _expiresAt,
    );

AcquisitionBroker _broker({Set<String>? allowed}) => AcquisitionBroker(
  allowedDestinations: allowed ?? <String>{_destinationId, _otherDestinationId},
);

void main() {
  setUpAll(() async {
    _reviewed = await acceptSyntheticModel(
      modelId: _modelId,
      weightsPath: _filePath,
    );
  });

  test('old permission stays inactive after revoke and re-grant', () {
    final receipt = _receipt();
    final consents = ConsentStore()..grant(receipt, now: receipt.grantedAt);
    final broker = _broker();
    final oldPermission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(oldPermission.isActiveAt(_now), isTrue);

    expect(consents.revoke('receipt-1'), isTrue);
    expect(oldPermission.isActiveAt(_now), isFalse);

    // Re-grant the exact same receipt value: the old permission must not
    // revive on value equality alone.
    consents.grant(receipt, now: receipt.grantedAt);
    expect(oldPermission.isActiveAt(_now), isFalse);

    final newPermission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(newPermission.isActiveAt(_now), isTrue);
    expect(oldPermission.isActiveAt(_now), isFalse);
  });

  test('every same-value grant advances the permission generation', () {
    final receipt = _receipt();
    final consents = ConsentStore()..grant(receipt, now: receipt.grantedAt);
    final broker = _broker();
    final oldPermission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(oldPermission.isActiveAt(_now), isTrue);

    // A grant operation establishes a distinct generation even when the
    // receipt's value and ID are unchanged.
    consents.grant(receipt, now: receipt.grantedAt);
    expect(oldPermission.isActiveAt(_now), isFalse);

    final newPermission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(newPermission.isActiveAt(_now), isTrue);
    expect(oldPermission.isActiveAt(_now), isFalse);
  });

  test('old permission stays inactive after clear and re-grant', () {
    final receipt = _receipt();
    final consents = ConsentStore()..grant(receipt, now: receipt.grantedAt);
    final broker = _broker();
    final oldPermission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(oldPermission.isActiveAt(_now), isTrue);

    consents.clear();
    expect(oldPermission.isActiveAt(_now), isFalse);

    consents.grant(receipt, now: receipt.grantedAt);
    expect(oldPermission.isActiveAt(_now), isFalse);

    final newPermission = broker.authorize(
      request: _request(),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(newPermission.isActiveAt(_now), isTrue);
    expect(oldPermission.isActiveAt(_now), isFalse);
  });

  test('an unrelated permission remains valid across re-grant', () {
    final consents = ConsentStore()
      ..grant(
        _receipt(id: 'receipt-1', partyId: _destinationId),
        now: _requestedAt,
      )
      ..grant(
        _receipt(id: 'receipt-2', partyId: _otherDestinationId),
        now: _requestedAt,
      );
    final broker = _broker();

    final permission = broker.authorize(
      request: _request(destinationId: _destinationId),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    final unrelated = broker.authorize(
      request: _request(destinationId: _otherDestinationId),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(permission.isActiveAt(_now), isTrue);
    expect(unrelated.isActiveAt(_now), isTrue);

    // Revoke and re-grant only the first party's receipt.
    expect(consents.revoke('receipt-1'), isTrue);
    expect(permission.isActiveAt(_now), isFalse);
    expect(unrelated.isActiveAt(_now), isTrue);

    consents.grant(
      _receipt(id: 'receipt-1', partyId: _destinationId),
      now: _requestedAt,
    );
    expect(permission.isActiveAt(_now), isFalse);
    expect(unrelated.isActiveAt(_now), isTrue);

    // Party binding is preserved: each destination still resolves to its own
    // receipt, and the unrelated permission never lapsed.
    expect(
      consents
          .activeFor(
            _reviewed.manifestDigest,
            _reviewed.termsDigest,
            ConsentPurpose.translation,
            _capabilityId,
            _modelId,
            _otherDestinationId,
          )
          ?.id,
      'receipt-2',
    );
    final renewed = broker.authorize(
      request: _request(destinationId: _destinationId),
      authorization: _reviewed,
      consents: consents,
      now: _now,
    );
    expect(renewed.isActiveAt(_now), isTrue);
    expect(unrelated.isActiveAt(_now), isTrue);
  });
}
