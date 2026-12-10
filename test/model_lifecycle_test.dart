import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/model_lifecycle.dart';

const String id =
    'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';

void expectInvalidTransition(
  ModelLifecycleFailure failure,
  void Function() action,
) {
  expect(
    action,
    throwsA(
      isA<ModelLifecycleException>().having(
        (e) => e.failure,
        'failure',
        failure,
      ),
    ),
  );
}

/// Expects [action] to throw an invalid-transition exception naming [attempted]
/// from [from], without leaking the model identity, and to leave [model]
/// in the same state afterwards.
void expectStaleRejected(
  ModelLifecycle model,
  void Function() action,
  String attempted,
  ModelState from,
) {
  final before = model.state;
  expect(before, from);
  try {
    action();
    fail('expected $attempted to be refused');
  } on ModelLifecycleException catch (e) {
    expect(e.failure, ModelLifecycleFailure.invalidTransition);
    expect(e.from, from);
    expect(e.attempted, attempted);
    expect(
      e.toString(),
      'ModelLifecycleException(invalidTransition: $attempted from ${from.name})',
    );
    expect(e.toString(), isNot(contains(id)));
  }
  expect(model.state, before);
}

/// Advance a fresh lifecycle to the installed (released) state.
ModelLifecycle installedModel() {
  final model = ModelLifecycle(id);
  final consent = model.requestConsent();
  final acquisition = model.grantConsent(consent);
  final inspection = model.acquisitionSucceeded(acquisition);
  model.inspectionSucceeded(inspection);
  return model;
}

/// Drive an installed model through changed terms and one of the three
/// abandoned/failed consent outcomes. The bytes stay registered.
ModelLifecycle fallbackModel(
  void Function(ModelLifecycle, ModelOperationHandle) failConsent,
) {
  final model = installedModel();
  final consent = model.termsChanged()!;
  failConsent(model, consent);
  expect(model.state, ModelState.installed);
  return model;
}

/// A fallback to installed is not load-eligible, and its refusal is a plain
/// invalidTransition naming only the state and operation.
void expectLoadRefused(ModelLifecycle model) {
  try {
    model.beginLoad();
    fail('expected beginLoad to be refused');
  } on ModelLifecycleException catch (e) {
    expect(e.failure, ModelLifecycleFailure.invalidTransition);
    expect(e.from, ModelState.installed);
    expect(e.attempted, 'beginLoad');
    const message =
        'ModelLifecycleException(invalidTransition: beginLoad from installed)';
    expect(e.toString(), message);
    expect(e.toString(), isNot(contains(id)));
    expect(
      e.toString().codeUnits.any((code) => code < 0x20 || code == 0x7f),
      isFalse,
    );
  }
  expect(model.state, ModelState.installed);
}

/// Offline controls of a fallback model must not be lost with load eligibility.
void expectFallbackControlsReachable(
  void Function(ModelLifecycle, ModelOperationHandle) failConsent,
) {
  final deletable = fallbackModel(failConsent);
  deletable.requestDeletion();
  expect(deletable.state, ModelState.pendingDeletion);

  final reconsent = fallbackModel(failConsent);
  final handle = reconsent.requestConsent();
  expect(reconsent.state, ModelState.awaitingConsent);
  // Clean up the pending consent so the helper leaves no dangling handle.
  reconsent.declineConsent(handle);
}

/// Only a new consent followed by successful acquisition and inspection
/// restores loading; consent alone is not enough.
void expectFreshCycleRestoresLoad(ModelLifecycle model) {
  final consent = model.requestConsent();
  final acquisition = model.grantConsent(consent);
  final inspection = model.acquisitionSucceeded(acquisition);
  model.inspectionSucceeded(inspection);
  expect(model.state, ModelState.installed);
  final load = model.beginLoad();
  model.loadSucceeded(load);
  expect(model.state, ModelState.available);
}

// Design §10.3 states and §7.2 flow. That this module never reads a file,
// invokes an engine, uses networking/persistence or wires UI cannot be probed
// in pure Dart; it is enforced structurally: lib/model_lifecycle.dart has no
// imports at all. These tests exercise only the reported state transitions.
void main() {
  test('construction starts at candidate and keeps the opaque identity', () {
    final model = ModelLifecycle(id);
    expect(model.state, ModelState.candidate);
    expect(model.isTerminal, isFalse);
    expect(model.manifestDigest, id);
  });

  test('happy path moves through every forward state to deleted', () {
    final model = ModelLifecycle(id);
    final consent = model.requestConsent();
    final acquisition = model.grantConsent(consent);
    final inspection = model.acquisitionSucceeded(acquisition);
    model.inspectionSucceeded(inspection);
    final load = model.beginLoad();
    model.loadSucceeded(load);
    final release = model.beginRelease();
    model.releaseSucceeded(release);
    model.requestDeletion();
    expect(model.state, ModelState.pendingDeletion);
    expect(model.isTerminal, isTrue);
  });

  test('each intermediate state is observable', () {
    final model = ModelLifecycle(id);
    final consent = model.requestConsent();
    expect(model.state, ModelState.awaitingConsent);
    final acquisition = model.grantConsent(consent);
    expect(model.state, ModelState.acquiring);
    final inspection = model.acquisitionSucceeded(acquisition);
    expect(model.state, ModelState.inspecting);
    model.inspectionSucceeded(inspection);
    expect(model.state, ModelState.installed);
    final load = model.beginLoad();
    expect(model.state, ModelState.loading);
    model.loadSucceeded(load);
    expect(model.state, ModelState.available);
    final release = model.beginRelease();
    expect(model.state, ModelState.releasing);
    model.releaseSucceeded(release);
    expect(model.state, ModelState.installed);
  });

  test('consent decline discards the candidate', () {
    final model = ModelLifecycle(id);
    final consent = model.requestConsent();
    model.declineConsent(consent);
    expect(model.state, ModelState.candidate);
  });

  test('interrupted acquisition discards the candidate', () {
    final model = ModelLifecycle(id);
    final consent = model.requestConsent();
    final acquisition = model.grantConsent(consent);
    model.acquisitionFailed(acquisition);
    expect(model.state, ModelState.candidate);
  });

  test('failed inspection discards the candidate', () {
    final model = ModelLifecycle(id);
    final consent = model.requestConsent();
    final acquisition = model.grantConsent(consent);
    final inspection = model.acquisitionSucceeded(acquisition);
    model.inspectionFailed(inspection);
    expect(model.state, ModelState.candidate);
  });

  test('failed load stays installed and can be reloaded', () {
    final model = installedModel();
    final first = model.beginLoad();
    model.loadFailed(first);
    expect(model.state, ModelState.installed);
    final second = model.beginLoad();
    model.loadSucceeded(second);
    expect(model.state, ModelState.available);
  });

  test('changed terms require fresh consent and full re-validation', () {
    final model = installedModel();
    final consent = model.termsChanged()!;
    expect(model.state, ModelState.awaitingConsent);
    // Re-consent does not skip acquisition or inspection: a stale inspection
    // handle cannot exist here, and using the consent handle as inspection
    // must fail without moving state.
    expectStaleRejected(
      model,
      () => model.inspectionSucceeded(consent),
      'inspectionSucceeded',
      ModelState.awaitingConsent,
    );
    final acquisition = model.grantConsent(consent);
    final inspection = model.acquisitionSucceeded(acquisition);
    model.inspectionSucceeded(inspection);
    expect(model.state, ModelState.installed);
  });

  test('terms change while available requires release before re-consent', () {
    final model = installedModel();
    final load = model.beginLoad();
    model.loadSucceeded(load);
    expect(model.state, ModelState.available);
    // Invalidation is immediate: no consent handle, straight to
    // releaseRequired.
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.releaseRequired);
    expect(model.isTerminal, isFalse);
    // A consent cycle is not exposed while the old load is still held.
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestConsent,
    );
    expect(model.state, ModelState.releaseRequired);
    // Loading again is refused; only release is reachable.
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.beginLoad,
    );
    expect(model.state, ModelState.releaseRequired);
    final release = model.beginRelease();
    expect(model.state, ModelState.releasing);
    model.releaseSucceeded(release);
    expect(model.state, ModelState.installed);
    final consent = model.termsChanged()!;
    expect(model.state, ModelState.awaitingConsent);
    // Leave the model in a clean ended state for the test.
    model.declineConsent(consent);
  });

  test('deletion is refused while loaded and allowed only after release', () {
    final model = installedModel();
    final load = model.beginLoad();
    model.loadSucceeded(load);
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestDeletion,
    );
    expect(model.state, ModelState.available);
    final release = model.beginRelease();
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestDeletion,
    );
    expect(model.state, ModelState.releasing);
    model.releaseSucceeded(release);
    model.requestDeletion();
    expect(model.state, ModelState.pendingDeletion);
  });

  test('out-of-order transitions fail closed without changing state', () {
    final model = ModelLifecycle(id);
    final other = ModelLifecycle(id);
    final foreignConsent = other.requestConsent();
    expectStaleRejected(
      model,
      () => model.grantConsent(foreignConsent),
      'grantConsent',
      ModelState.candidate,
    );
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.beginLoad,
    );
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestDeletion,
    );
    expect(model.state, ModelState.candidate);
  });

  test('leaving the terminal state fails closed', () {
    final model = installedModel();
    model.requestDeletion();
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestConsent,
    );
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.beginLoad,
    );
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestDeletion,
    );
    expect(model.state, ModelState.pendingDeletion);
    expect(model.isTerminal, isTrue);
  });

  test('exception names only the failure, from-state and operation', () {
    final model = ModelLifecycle(id);
    final loadHandle = () {
      final installed = installedModel();
      return installed.beginLoad();
    }();
    // loadHandle belongs to another instance, so presenting it here must be
    // refused without leaking either identity.
    try {
      model.loadSucceeded(loadHandle);
      fail('expected a refusal');
    } on ModelLifecycleException catch (e) {
      expect(e.failure, ModelLifecycleFailure.invalidTransition);
      expect(e.from, ModelState.candidate);
      expect(e.attempted, 'loadSucceeded');
      expect(
        e.toString(),
        'ModelLifecycleException(invalidTransition: loadSucceeded from candidate)',
      );
      expect(e.toString(), isNot(contains(id)));
    }
    expect(model.state, ModelState.candidate);
  });

  // Reviewer finding seq 55: an already-installed model whose changed terms
  // are declined (or whose re-consent re-acquisition/re-inspection fails) must
  // remain deletable; it is still registered, just not usable under new terms.
  test('declining re-consent keeps an installed model deletable', () {
    final model = installedModel();
    final consent = model.termsChanged()!;
    model.declineConsent(consent);
    expect(model.state, ModelState.installed);
    expect(model.isTerminal, isFalse);
    model.requestDeletion();
    expect(model.state, ModelState.pendingDeletion);
  });

  test('failed re-acquisition after re-consent keeps the model deletable', () {
    final model = installedModel();
    final consent = model.termsChanged()!;
    final acquisition = model.grantConsent(consent);
    model.acquisitionFailed(acquisition);
    expect(model.state, ModelState.installed);
    model.requestDeletion();
    expect(model.state, ModelState.pendingDeletion);
  });

  test('failed re-inspection after re-consent keeps the model deletable', () {
    final model = installedModel();
    final consent = model.termsChanged()!;
    final acquisition = model.grantConsent(consent);
    final inspection = model.acquisitionSucceeded(acquisition);
    model.inspectionFailed(inspection);
    expect(model.state, ModelState.installed);
    model.requestDeletion();
    expect(model.state, ModelState.pendingDeletion);
  });

  test('declined re-consent keeps bytes installed but refuses load', () {
    void failConsent(ModelLifecycle model, ModelOperationHandle consent) =>
        model.declineConsent(consent);
    final model = fallbackModel(failConsent);
    expectLoadRefused(model);
    expectFallbackControlsReachable(failConsent);
    expectFreshCycleRestoresLoad(model);
  });

  test('failed re-acquisition keeps bytes installed but refuses load', () {
    void failConsent(ModelLifecycle model, ModelOperationHandle consent) {
      final acquisition = model.grantConsent(consent);
      model.acquisitionFailed(acquisition);
    }

    final model = fallbackModel(failConsent);
    expectLoadRefused(model);
    expectFallbackControlsReachable(failConsent);
    expectFreshCycleRestoresLoad(model);
  });

  test('failed re-inspection keeps bytes installed but refuses load', () {
    void failConsent(ModelLifecycle model, ModelOperationHandle consent) {
      final acquisition = model.grantConsent(consent);
      final inspection = model.acquisitionSucceeded(acquisition);
      model.inspectionFailed(inspection);
    }

    final model = fallbackModel(failConsent);
    expectLoadRefused(model);
    expectFallbackControlsReachable(failConsent);
    expectFreshCycleRestoresLoad(model);
  });

  test('a new consent cycle on an installed model also suspends loading', () {
    final model = installedModel();
    final consent = model.requestConsent();
    model.declineConsent(consent);
    expectLoadRefused(model);
    expectFreshCycleRestoresLoad(model);
  });

  test('first-consent failures still discard an unregistered candidate', () {
    final declined = ModelLifecycle(id);
    final declinedConsent = declined.requestConsent();
    declined.declineConsent(declinedConsent);
    expect(declined.state, ModelState.candidate);
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      declined.requestDeletion,
    );
    final failed = ModelLifecycle(id);
    final failedConsent = failed.requestConsent();
    final failedAcquisition = failed.grantConsent(failedConsent);
    failed.acquisitionFailed(failedAcquisition);
    expect(failed.state, ModelState.candidate);
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      failed.requestDeletion,
    );
  });

  test('stale consent, acquisition and inspection completions are rejected after retry', () {
    // Stale consent: a declined fallback is not load-eligible, a retry starts
    // a new consent, and both completions of the superseded handle stay dead.
    final consentModel = installedModel();
    final consentA = consentModel.termsChanged()!;
    consentModel.declineConsent(consentA);
    expect(consentModel.state, ModelState.installed);
    expectLoadRefused(consentModel);
    final consentB = consentModel.requestConsent();
    expectStaleRejected(
      consentModel,
      () => consentModel.grantConsent(consentA),
      'grantConsent',
      ModelState.awaitingConsent,
    );
    expectStaleRejected(
      consentModel,
      () => consentModel.declineConsent(consentA),
      'declineConsent',
      ModelState.awaitingConsent,
    );
    // The current consent still completes and restores loading.
    final consentAcquisition = consentModel.grantConsent(consentB);
    final consentInspection = consentModel.acquisitionSucceeded(
      consentAcquisition,
    );
    consentModel.inspectionSucceeded(consentInspection);
    final consentLoad = consentModel.beginLoad();
    consentModel.loadSucceeded(consentLoad);
    expect(consentModel.state, ModelState.available);

    // Stale acquisition: the failed attempt's handle is dead once a new
    // acquisition starts; the current handle still completes.
    final acquisitionModel = ModelLifecycle(id);
    final failedAcquisition = acquisitionModel.grantConsent(
      acquisitionModel.requestConsent(),
    );
    acquisitionModel.acquisitionFailed(failedAcquisition);
    final liveAcquisition = acquisitionModel.grantConsent(
      acquisitionModel.requestConsent(),
    );
    expectStaleRejected(
      acquisitionModel,
      () => acquisitionModel.acquisitionSucceeded(failedAcquisition),
      'acquisitionSucceeded',
      ModelState.acquiring,
    );
    expectStaleRejected(
      acquisitionModel,
      () => acquisitionModel.acquisitionFailed(failedAcquisition),
      'acquisitionFailed',
      ModelState.acquiring,
    );
    final liveInspection = acquisitionModel.acquisitionSucceeded(
      liveAcquisition,
    );
    acquisitionModel.inspectionSucceeded(liveInspection);
    expect(acquisitionModel.state, ModelState.installed);

    // Stale inspection: the same pattern one phase later, for both outcomes.
    final inspectionModel = ModelLifecycle(id);
    final failedInspection = inspectionModel.acquisitionSucceeded(
      inspectionModel.grantConsent(inspectionModel.requestConsent()),
    );
    inspectionModel.inspectionFailed(failedInspection);
    final retryInspection = inspectionModel.acquisitionSucceeded(
      inspectionModel.grantConsent(inspectionModel.requestConsent()),
    );
    expectStaleRejected(
      inspectionModel,
      () => inspectionModel.inspectionSucceeded(failedInspection),
      'inspectionSucceeded',
      ModelState.inspecting,
    );
    expectStaleRejected(
      inspectionModel,
      () => inspectionModel.inspectionFailed(failedInspection),
      'inspectionFailed',
      ModelState.inspecting,
    );
    inspectionModel.inspectionSucceeded(retryInspection);
    expect(inspectionModel.state, ModelState.installed);
    final inspectionLoad = inspectionModel.beginLoad();
    inspectionModel.loadSucceeded(inspectionLoad);
    expect(inspectionModel.state, ModelState.available);
  });

  test('stale load and release callbacks are rejected after retry', () {
    // A failed load keeps load eligibility; both completions of the
    // superseded load handle stay dead once loading restarts.
    final model = installedModel();
    final loadA = model.beginLoad();
    model.loadFailed(loadA);
    final loadB = model.beginLoad();
    expectStaleRejected(
      model,
      () => model.loadSucceeded(loadA),
      'loadSucceeded',
      ModelState.loading,
    );
    expectStaleRejected(
      model,
      () => model.loadFailed(loadA),
      'loadFailed',
      ModelState.loading,
    );
    model.loadSucceeded(loadB);
    expect(model.state, ModelState.available);

    // The stale release cannot complete the new release, and a fresh load
    // still works afterwards, so eligibility is unchanged.
    final releaseA = model.beginRelease();
    model.releaseSucceeded(releaseA);
    final reload = model.beginLoad();
    model.loadSucceeded(reload);
    final releaseB = model.beginRelease();
    expectStaleRejected(
      model,
      () => model.releaseSucceeded(releaseA),
      'releaseSucceeded',
      ModelState.releasing,
    );
    model.releaseSucceeded(releaseB);
    expect(model.state, ModelState.installed);
    final afterRelease = model.beginLoad();
    model.loadSucceeded(afterRelease);
    expect(model.state, ModelState.available);
  });

  test(
    'foreign, wrong-kind and reused handles fail without changing state',
    () {
      // Handles name only the kind and never leak the model identity.
      final other = ModelLifecycle(id);
      final foreignConsent = other.requestConsent();
      expect(foreignConsent.toString(), 'ModelOperationHandle(consent)');
      expect(foreignConsent.toString(), isNot(contains(id)));

      // A foreign-instance handle is refused and both lifecycles keep working.
      final model = ModelLifecycle(id);
      final consent = model.requestConsent();
      expectStaleRejected(
        model,
        () => model.grantConsent(foreignConsent),
        'grantConsent',
        ModelState.awaitingConsent,
      );
      expect(other.state, ModelState.awaitingConsent);
      final acquisition = model.grantConsent(consent);

      // A handle of the wrong kind is refused even with the right owner.
      expectStaleRejected(
        model,
        () => model.acquisitionSucceeded(consent),
        'acquisitionSucceeded',
        ModelState.acquiring,
      );

      // A consumed handle cannot be reused for either consent outcome, and the
      // live handle is unaffected.
      final inspection = model.acquisitionSucceeded(acquisition);
      expectStaleRejected(
        model,
        () => model.grantConsent(consent),
        'grantConsent',
        ModelState.inspecting,
      );
      expectStaleRejected(
        model,
        () => model.declineConsent(consent),
        'declineConsent',
        ModelState.inspecting,
      );
      model.inspectionSucceeded(inspection);
      expect(model.state, ModelState.installed);
      final load = model.beginLoad();
      model.loadSucceeded(load);
      expect(model.state, ModelState.available);
    },
  );

  test('termsChanged supersedes a pending consent cycle', () {
    // From awaitingConsent: the old consent handle dies and the fresh one
    // completes through a full cycle to a loadable install.
    final fromConsent = installedModel();
    final staleConsent = fromConsent.termsChanged()!;
    expect(fromConsent.state, ModelState.awaitingConsent);
    final freshConsent = fromConsent.termsChanged()!;
    expect(fromConsent.state, ModelState.awaitingConsent);
    expectStaleRejected(
      fromConsent,
      () => fromConsent.grantConsent(staleConsent),
      'grantConsent',
      ModelState.awaitingConsent,
    );
    expectStaleRejected(
      fromConsent,
      () => fromConsent.declineConsent(staleConsent),
      'declineConsent',
      ModelState.awaitingConsent,
    );
    final consentAcquisition = fromConsent.grantConsent(freshConsent);
    final consentInspection = fromConsent.acquisitionSucceeded(
      consentAcquisition,
    );
    fromConsent.inspectionSucceeded(consentInspection);
    expect(fromConsent.state, ModelState.installed);
    final consentLoad = fromConsent.beginLoad();
    fromConsent.loadSucceeded(consentLoad);
    expect(fromConsent.state, ModelState.available);

    // From acquiring: both acquisition outcomes of the old handle are
    // refused and the fresh consent still completes.
    final fromAcquisition = installedModel();
    final consumed = fromAcquisition.termsChanged()!;
    final staleAcquisition = fromAcquisition.grantConsent(consumed);
    expect(fromAcquisition.state, ModelState.acquiring);
    final freshFromAcquiring = fromAcquisition.termsChanged()!;
    expect(fromAcquisition.state, ModelState.awaitingConsent);
    expectStaleRejected(
      fromAcquisition,
      () => fromAcquisition.acquisitionSucceeded(staleAcquisition),
      'acquisitionSucceeded',
      ModelState.awaitingConsent,
    );
    expectStaleRejected(
      fromAcquisition,
      () => fromAcquisition.acquisitionFailed(staleAcquisition),
      'acquisitionFailed',
      ModelState.awaitingConsent,
    );
    final reacquisition = fromAcquisition.grantConsent(freshFromAcquiring);
    final reinspection = fromAcquisition.acquisitionSucceeded(reacquisition);
    fromAcquisition.inspectionSucceeded(reinspection);
    expect(fromAcquisition.state, ModelState.installed);

    // From inspecting: both inspection outcomes of the old handle are
    // refused, and declining the fresh consent stays installed without load.
    final fromInspection = installedModel();
    final inspectionConsent = fromInspection.termsChanged()!;
    final inspectionAcquisition = fromInspection.grantConsent(
      inspectionConsent,
    );
    final staleInspection = fromInspection.acquisitionSucceeded(
      inspectionAcquisition,
    );
    expect(fromInspection.state, ModelState.inspecting);
    final freshFromInspecting = fromInspection.termsChanged()!;
    expect(fromInspection.state, ModelState.awaitingConsent);
    expectStaleRejected(
      fromInspection,
      () => fromInspection.inspectionSucceeded(staleInspection),
      'inspectionSucceeded',
      ModelState.awaitingConsent,
    );
    expectStaleRejected(
      fromInspection,
      () => fromInspection.inspectionFailed(staleInspection),
      'inspectionFailed',
      ModelState.awaitingConsent,
    );
    fromInspection.declineConsent(freshFromInspecting);
    expect(fromInspection.state, ModelState.installed);
    expectLoadRefused(fromInspection);
  });

  test(
    'failed release enters an uncertain state that refuses unsafe actions',
    () {
      ModelLifecycle availableModel() {
        final model = installedModel();
        final load = model.beginLoad();
        model.loadSucceeded(load);
        return model;
      }

      final model = availableModel();
      final release = model.beginRelease();
      expect(model.state, ModelState.releasing);
      model.releaseFailed(release);
      expect(model.state, ModelState.releaseFailed);
      expect(model.isTerminal, isFalse);

      // No load, delete or fresh consent path is exposed while uncertain.
      // A terms change invalidates immediately but keeps the retry handle.
      expectInvalidTransition(
        ModelLifecycleFailure.invalidTransition,
        model.beginLoad,
      );
      expect(model.state, ModelState.releaseFailed);
      expectInvalidTransition(
        ModelLifecycleFailure.invalidTransition,
        model.requestDeletion,
      );
      expect(model.state, ModelState.releaseFailed);
      expect(model.termsChanged(), isNull);
      expect(model.state, ModelState.releaseFailed);
      expectInvalidTransition(
        ModelLifecycleFailure.invalidTransition,
        model.requestConsent,
      );
      expect(model.state, ModelState.releaseFailed);

      // The consumed handle cannot complete again either way.
      expectStaleRejected(
        model,
        () => model.releaseSucceeded(release),
        'releaseSucceeded',
        ModelState.releaseFailed,
      );
      expectStaleRejected(
        model,
        () => model.releaseFailed(release),
        'releaseFailed',
        ModelState.releaseFailed,
      );
    },
  );

  test('stale and foreign release handles fail without changing state', () {
    ModelLifecycle availableModel() {
      final model = installedModel();
      final load = model.beginLoad();
      model.loadSucceeded(load);
      return model;
    }

    final model = availableModel();
    final first = model.beginRelease();
    model.releaseFailed(first);
    expect(model.state, ModelState.releaseFailed);
    final retry = model.beginRelease();
    expect(model.state, ModelState.releasing);

    // The superseded handle is dead for both outcomes.
    expectStaleRejected(
      model,
      () => model.releaseSucceeded(first),
      'releaseSucceeded',
      ModelState.releasing,
    );
    expectStaleRejected(
      model,
      () => model.releaseFailed(first),
      'releaseFailed',
      ModelState.releasing,
    );

    // A foreign-instance release handle is refused as well.
    final other = availableModel();
    final foreign = other.beginRelease();
    expectStaleRejected(
      model,
      () => model.releaseSucceeded(foreign),
      'releaseSucceeded',
      ModelState.releasing,
    );
    expectStaleRejected(
      model,
      () => model.releaseFailed(foreign),
      'releaseFailed',
      ModelState.releasing,
    );
    expect(other.state, ModelState.releasing);

    // A repeated failure stays uncertain; the retried handle is then dead.
    model.releaseFailed(retry);
    expect(model.state, ModelState.releaseFailed);
    expect(model.isTerminal, isFalse);
    expectStaleRejected(
      model,
      () => model.releaseSucceeded(retry),
      'releaseSucceeded',
      ModelState.releaseFailed,
    );
    expectStaleRejected(
      model,
      () => model.releaseFailed(retry),
      'releaseFailed',
      ModelState.releaseFailed,
    );
  });

  test(
    'retry after failed release confirms installed and restores controls',
    () {
      ModelLifecycle availableModel() {
        final model = installedModel();
        final load = model.beginLoad();
        model.loadSucceeded(load);
        return model;
      }

      final model = availableModel();
      final failed = model.beginRelease();
      model.releaseFailed(failed);
      // Deletion and a fresh consent cycle are refused until the retry is
      // confirmed. (A terms change is not refused: it invalidates
      // immediately; see the invalidation tests below.)
      expectInvalidTransition(
        ModelLifecycleFailure.invalidTransition,
        model.requestDeletion,
      );
      expectInvalidTransition(
        ModelLifecycleFailure.invalidTransition,
        model.requestConsent,
      );

      // Only a confirming success returns to installed.
      final retry = model.beginRelease();
      expect(model.state, ModelState.releasing);
      model.releaseSucceeded(retry);
      expect(model.state, ModelState.installed);
      expect(model.isTerminal, isFalse);

      // Registration and load eligibility were preserved: loading works
      // without a fresh consent cycle.
      final load = model.beginLoad();
      model.loadSucceeded(load);
      expect(model.state, ModelState.available);

      // Later deletion and re-consent are reachable only after confirmation.
      final release = model.beginRelease();
      model.releaseSucceeded(release);
      expect(model.state, ModelState.installed);
      final consent = model.termsChanged()!;
      expect(model.state, ModelState.awaitingConsent);
      model.declineConsent(consent);
      expect(model.state, ModelState.installed);
      model.requestDeletion();
      expect(model.state, ModelState.pendingDeletion);
      expect(model.isTerminal, isTrue);
    },
  );

  test('terms change during loading forces release on late success', () {
    final model = installedModel();
    final load = model.beginLoad();
    expect(model.state, ModelState.loading);
    // Invalidation keeps the pending load handle and returns no consent.
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.loading);
    // A repeated invalidation while still loading stays loading.
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.loading);
    // The old load still completes for cleanup, but never becomes available.
    model.loadSucceeded(load);
    expect(model.state, ModelState.releaseRequired);
    // The invalidated load is not job-available: only release is reachable.
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.beginLoad,
    );
    expect(model.state, ModelState.releaseRequired);
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestConsent,
    );
    expect(model.state, ModelState.releaseRequired);
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestDeletion,
    );
    expect(model.state, ModelState.releaseRequired);
    final release = model.beginRelease();
    expect(model.state, ModelState.releasing);
    model.releaseSucceeded(release);
    expect(model.state, ModelState.installed);
    // The confirmed release did not restore eligibility.
    expectLoadRefused(model);
  });

  test('terms change during loading then load failure stays ineligible', () {
    final model = installedModel();
    final load = model.beginLoad();
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.loading);
    model.loadFailed(load);
    expect(model.state, ModelState.installed);
    expectLoadRefused(model);
    // Only a full consent cycle restores loading.
    expectFreshCycleRestoresLoad(model);
  });

  test('terms change during a pending release keeps the release handle', () {
    final model = installedModel();
    final load = model.beginLoad();
    model.loadSucceeded(load);
    expect(model.state, ModelState.available);
    final release = model.beginRelease();
    expect(model.state, ModelState.releasing);
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.releasing);
    // A repeated invalidation keeps the same pending release.
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.releasing);
    // The preserved handle still completes the release for cleanup.
    model.releaseSucceeded(release);
    expect(model.state, ModelState.installed);
    expectLoadRefused(model);
    // No re-consent shortcut: a stale release handle stays dead.
    expectStaleRejected(
      model,
      () => model.releaseSucceeded(release),
      'releaseSucceeded',
      ModelState.installed,
    );
  });

  test('release failure and retry after invalidation need no re-consent', () {
    ModelLifecycle availableModel() {
      final model = installedModel();
      final load = model.beginLoad();
      model.loadSucceeded(load);
      return model;
    }

    // Invalidate while available, then fail the required release.
    final model = availableModel();
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.releaseRequired);
    final first = model.beginRelease();
    expect(model.state, ModelState.releasing);
    model.releaseFailed(first);
    expect(model.state, ModelState.releaseFailed);
    // Still no consent, load or delete path; only a retry is reachable.
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.releaseFailed);
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestConsent,
    );
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.beginLoad,
    );
    expectInvalidTransition(
      ModelLifecycleFailure.invalidTransition,
      model.requestDeletion,
    );
    // The retry needs no re-consent and succeeds without restoring load.
    final retry = model.beginRelease();
    expect(model.state, ModelState.releasing);
    model.releaseSucceeded(retry);
    expect(model.state, ModelState.installed);
    expectLoadRefused(model);
    expectFreshCycleRestoresLoad(model);
  });

  test('no old load after a confirmed release following invalidation', () {
    final model = installedModel();
    final load = model.beginLoad();
    model.loadSucceeded(load);
    expect(model.termsChanged(), isNull);
    expect(model.state, ModelState.releaseRequired);
    final release = model.beginRelease();
    model.releaseSucceeded(release);
    expect(model.state, ModelState.installed);
    // Old eligibility is permanently gone: loading stays refused and the
    // stale release handle cannot reopen anything.
    expectLoadRefused(model);
    expectStaleRejected(
      model,
      () => model.releaseSucceeded(release),
      'releaseSucceeded',
      ModelState.installed,
    );
    expectStaleRejected(
      model,
      () => model.releaseFailed(release),
      'releaseFailed',
      ModelState.installed,
    );
    // Deletion stays reachable, and a fresh cycle restores loading.
    model.requestDeletion();
    expect(model.state, ModelState.pendingDeletion);
  });
}
