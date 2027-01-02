import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/resource_controller.dart';

ResourceConfig config({
  int hostBytes = 1024,
  int acceleratorBytes = 512,
  int maxQueuedJobs = 2,
  Duration idleDuration = const Duration(seconds: 30),
  String thermalRetreatAt = 'critical',
  bool retreatInLowPower = false,
  bool retreatOnSaturatedLoad = true,
  bool retreatOnBackgroundPriority = true,
}) => ResourceConfig(
  hostMemoryBudgetBytes: hostBytes,
  acceleratorMemoryBudgetBytes: acceleratorBytes,
  maxQueuedJobs: maxQueuedJobs,
  idleDuration: idleDuration,
  thermalRetreatAt: thermalRetreatAt,
  retreatInLowPower: retreatInLowPower,
  retreatOnSaturatedLoad: retreatOnSaturatedLoad,
  retreatOnBackgroundPriority: retreatOnBackgroundPriority,
);

/// Admit one model-requiring job so later decisions have a reference to act on.
({ResourceController controller, ResourceJobHandle handle}) holdingAdmission() {
  final controller = ResourceController(config());
  final admission = controller.requestJob(requiresModel: true);
  assert(admission.decision == ResourceDecision.admit);
  return (controller: controller, handle: admission.handle!);
}

void expectInvalid(String attempted, void Function() action) {
  expect(
    action,
    throwsA(
      isA<ResourceException>()
          .having((e) => e.failure, 'failure', isNot(null))
          .having((e) => e.attempted, 'attempted', attempted),
    ),
  );
}

// This module has no imports and no I/O, timers, channels, widgets or engine
// calls; that is enforced structurally. These tests only check the reported
// contract. No claim about measured memory release, platform support, thermal
// or power observation, engine/model adoption or quality is made here.
void main() {
  test('configuration is required and validated without hidden defaults', () {
    expectInvalid(
      'ResourceConfig.hostMemoryBudgetBytes',
      () => config(hostBytes: 0),
    );
    expectInvalid(
      'ResourceConfig.acceleratorMemoryBudgetBytes',
      () => config(acceleratorBytes: -1),
    );
    expectInvalid(
      'ResourceConfig.maxQueuedJobs',
      () => config(maxQueuedJobs: 0),
    );
    expectInvalid(
      'ResourceConfig.idleDuration',
      () => config(idleDuration: Duration.zero),
    );
    expectInvalid(
      'ResourceConfig.thermalRetreatAt',
      () => config(thermalRetreatAt: 'unknown'),
    );

    final controller = ResourceController(
      config(
        hostBytes: 4096,
        maxQueuedJobs: 3,
        idleDuration: const Duration(seconds: 7),
      ),
    );
    expect(controller.config.hostMemoryBudgetBytes, 4096);
    expect(controller.config.maxQueuedJobs, 3);
    expect(controller.config.idleDuration, const Duration(seconds: 7));
    expect(controller.state, ResourceState.active);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.queuedJobs, 0);
  });

  test('unknown advisory signals never fabricate a release', () {
    final held = holdingAdmission();
    final controller = held.controller;
    final decision = controller.observe(const ResourceObservation());
    expect(decision, ResourceDecision.admit);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.queuedJobs, 1);
    expect(controller.state, ResourceState.active);

    // Even caller-reported pressure is advisory: it may advise retreat but
    // never releases a reference, cancels a job or marks a reload here.
    final pressured = controller.observe(
      const ResourceObservation(
        thermal: AdvisoryThermal.critical,
        power: AdvisoryPower.lowPower,
        load: AdvisoryLoad.saturated,
        priority: AdvisoryPriority.background,
      ),
    );
    expect(pressured, ResourceDecision.retreat);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.queuedJobs, 1);
  });

  test('thermal and power retreat follow configured policy', () {
    final defaultPolicy = ResourceController(config());
    expect(
      defaultPolicy.observe(
        const ResourceObservation(
          thermal: AdvisoryThermal.severe,
          power: AdvisoryPower.lowPower,
        ),
      ),
      ResourceDecision.admit,
    );
    expect(
      defaultPolicy.observe(
        const ResourceObservation(thermal: AdvisoryThermal.critical),
      ),
      ResourceDecision.retreat,
    );

    final configuredPolicy = ResourceController(
      config(thermalRetreatAt: 'moderate', retreatInLowPower: true),
    );
    expect(
      configuredPolicy.observe(
        const ResourceObservation(thermal: AdvisoryThermal.moderate),
      ),
      ResourceDecision.retreat,
    );
    expect(
      configuredPolicy.observe(
        const ResourceObservation(power: AdvisoryPower.lowPower),
      ),
      ResourceDecision.retreat,
    );
    expect(
      configuredPolicy.observe(
        const ResourceObservation(systemLowMemory: true),
      ),
      ResourceDecision.retreat,
    );
    expect(
      configuredPolicy.observe(const ResourceObservation()),
      ResourceDecision.admit,
    );
  });

  test('Battery Saver preference is session-scoped and deployment wins', () {
    final controller = ResourceController(config());
    const lowPower = ResourceObservation(power: AdvisoryPower.lowPower);
    expect(
      controller.batterySaverPolicy,
      BatterySaverPolicy.allowRequestedTranslation,
    );
    expect(controller.batterySaverPolicyLocked, isFalse);
    expect(controller.observe(lowPower), ResourceDecision.admit);

    expect(
      controller.setBatterySaverPolicy(BatterySaverPolicy.pauseNewTranslation),
      isTrue,
    );
    expect(controller.wouldRetreatForBatterySaver(lowPower), isTrue);
    expect(
      controller
          .requestJob(requiresModel: true, observation: lowPower)
          .decision,
      ResourceDecision.retreat,
    );
    expect(controller.queuedJobs, 0);
    expect(
      controller.observe(const ResourceObservation()),
      ResourceDecision.admit,
    );
    expect(
      controller.observe(
        const ResourceObservation(power: AdvisoryPower.normal),
      ),
      ResourceDecision.admit,
    );

    expect(
      controller.setBatterySaverPolicy(
        BatterySaverPolicy.allowRequestedTranslation,
      ),
      isTrue,
    );
    expect(controller.observe(lowPower), ResourceDecision.admit);

    final enforced = ResourceController(config(retreatInLowPower: true));
    expect(enforced.batterySaverPolicyLocked, isTrue);
    expect(enforced.batterySaverPolicy, BatterySaverPolicy.pauseNewTranslation);
    expect(
      enforced.setBatterySaverPolicy(
        BatterySaverPolicy.allowRequestedTranslation,
      ),
      isFalse,
    );
    expect(enforced.observe(lowPower), ResourceDecision.retreat);
  });

  test('admission pressure releases a held model after active work drains', () {
    final controller = ResourceController(config());
    final initial = controller.requestJob(requiresModel: true);
    expect(controller.completeJob(initial.handle), ResourceDecision.admit);

    final pressure = controller.requestJob(
      requiresModel: true,
      observation: const ResourceObservation(systemLowMemory: true),
    );
    expect(pressure.decision, ResourceDecision.release);
    expect(pressure.handle, isNull);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);

    expect(controller.acknowledgeReload(), ResourceDecision.admit);
    final active = controller.requestJob(requiresModel: true);
    final deferredPressure = controller.requestJob(
      requiresModel: true,
      observation: const ResourceObservation(thermal: AdvisoryThermal.critical),
    );
    expect(deferredPressure.decision, ResourceDecision.retreat);
    expect(controller.canContinueModelJob(active.handle), isFalse);
    expect(controller.completeJob(active.handle), ResourceDecision.release);
    expect(controller.reloadNeeded, isTrue);
  });

  test(
    'resource pressure releases retained model after active work drains',
    () {
      final controller = ResourceController(config());
      final first = controller.requestJob(requiresModel: true);
      expect(controller.completeJob(first.handle), ResourceDecision.admit);

      expect(controller.requestRetreat(), ResourceDecision.release);
      expect(controller.holdsModelReference, isFalse);
      expect(controller.reloadNeeded, isTrue);

      expect(controller.acknowledgeReload(), ResourceDecision.admit);
      final active = controller.requestJob(requiresModel: true);
      expect(controller.requestRetreat(), ResourceDecision.retreat);
      expect(controller.canContinueModelJob(active.handle), isFalse);
      expect(controller.holdsModelReference, isTrue);
      expect(controller.completeJob(active.handle), ResourceDecision.release);
      expect(controller.holdsModelReference, isFalse);
      expect(controller.reloadNeeded, isTrue);
    },
  );

  test('known advisory pressure refuses admission without changing state', () {
    final controller = ResourceController(config());
    const observation = ResourceObservation(
      thermal: AdvisoryThermal.critical,
      power: AdvisoryPower.lowPower,
      load: AdvisoryLoad.saturated,
      priority: AdvisoryPriority.background,
    );
    expect(
      controller
          .requestJob(requiresModel: true, observation: observation)
          .decision,
      ResourceDecision.retreat,
    );
    expect(controller.queuedJobs, 0);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.state, ResourceState.active);

    // Unknown signals still admit, as do known-but-non-pressure signals.
    expect(
      controller
          .requestJob(
            requiresModel: false,
            observation: const ResourceObservation(
              thermal: AdvisoryThermal.moderate,
              power: AdvisoryPower.external,
              load: AdvisoryLoad.moderate,
              priority: AdvisoryPriority.normal,
            ),
          )
          .decision,
      ResourceDecision.admit,
    );
    expect(controller.queuedJobs, 1);
  });

  test('queue depth refuses further jobs and frees a slot on completion', () {
    final controller = ResourceController(config(maxQueuedJobs: 1));
    final first = controller.requestJob(requiresModel: true);
    expect(first.decision, ResourceDecision.admit);
    expect(first.handle, isNotNull);
    expect(
      () => controller.requestJob(requiresModel: false),
      throwsA(
        isA<ResourceException>().having(
          (e) => e.failure,
          'failure',
          ResourceFailure.queueFull,
        ),
      ),
    );
    expect(controller.queuedJobs, 1);
    expect(controller.holdsModelReference, isTrue);

    expect(controller.completeJob(first.handle), ResourceDecision.admit);
    expect(controller.queuedJobs, 0);
    final second = controller.requestJob(requiresModel: false);
    expect(second.decision, ResourceDecision.admit);
    expect(second.handle, isNotNull);
    expect(controller.queuedJobs, 1);
    expect(controller.completeJob(second.handle), ResourceDecision.admit);
    expect(
      () => controller.completeJob(second.handle),
      throwsA(
        isA<ResourceException>().having(
          (e) => e.failure,
          'failure',
          ResourceFailure.invalidTransition,
        ),
      ),
    );
  });

  test('shared host and accelerator budgets refuse admission fail-closed', () {
    final controller = ResourceController(
      config(hostBytes: 1000, acceleratorBytes: 200),
    );
    for (final observation in <ResourceObservation>[
      const ResourceObservation(hostMemoryBytes: 1001),
      const ResourceObservation(acceleratorMemoryBytes: 201),
    ]) {
      expect(
        () => controller.requestJob(
          requiresModel: true,
          observation: observation,
        ),
        throwsA(
          isA<ResourceException>().having(
            (e) => e.failure,
            'failure',
            ResourceFailure.budgetExceeded,
          ),
        ),
      );
      expect(controller.queuedJobs, 0);
      expect(controller.holdsModelReference, isFalse);
    }
    expect(
      controller.observe(const ResourceObservation(hostMemoryBytes: 1001)),
      ResourceDecision.retreat,
    );
    expect(
      controller
          .requestJob(
            requiresModel: true,
            observation: const ResourceObservation(hostMemoryBytes: 1000),
          )
          .decision,
      ResourceDecision.admit,
    );
    expect(controller.queuedJobs, 1);
  });

  test('negative memory observations are rejected without admission', () {
    final controller = ResourceController(config());
    for (final observation in <ResourceObservation>[
      const ResourceObservation(hostMemoryBytes: -1),
      const ResourceObservation(acceleratorMemoryBytes: -1),
    ]) {
      expect(
        () => controller.observe(observation),
        throwsA(
          isA<ResourceException>()
              .having(
                (e) => e.failure,
                'failure',
                ResourceFailure.invalidObservation,
              )
              .having((e) => e.attempted, 'attempted', 'observe'),
        ),
      );
      expect(
        () => controller.requestJob(
          requiresModel: true,
          observation: observation,
        ),
        throwsA(
          isA<ResourceException>()
              .having(
                (e) => e.failure,
                'failure',
                ResourceFailure.invalidObservation,
              )
              .having((e) => e.attempted, 'attempted', 'requestJob'),
        ),
      );
      expect(controller.queuedJobs, 0);
      expect(controller.holdsModelReference, isFalse);
      expect(controller.reloadNeeded, isFalse);
    }
  });

  test('background releases the reference and marks reload needed', () {
    final held = holdingAdmission();
    final controller = held.controller;
    expect(controller.completeJob(held.handle), ResourceDecision.admit);
    expect(controller.enterBackground(), ResourceDecision.release);
    expect(controller.state, ResourceState.background);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);
    // Jobs are not admitted in the background and the queue is unchanged.
    final refused = controller.requestJob(requiresModel: false);
    expect(refused.decision, ResourceDecision.hold);
    expect(refused.handle, isNull);
    expect(controller.queuedJobs, 0);
    expect(controller.enterBackground(), ResourceDecision.reloadNeeded);
  });

  test('idle release uses the caller-configured duration only', () {
    final held = holdingAdmission();
    final controller = held.controller;
    expect(controller.completeJob(held.handle), ResourceDecision.admit);
    expect(
      controller.observeIdle(const Duration(seconds: 29)),
      ResourceDecision.hold,
    );
    expect(controller.holdsModelReference, isTrue);
    expect(
      controller.observeIdle(const Duration(seconds: 30)),
      ResourceDecision.release,
    );
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);

    final shortIdle = ResourceController(
      config(idleDuration: const Duration(seconds: 5)),
    );
    final shortAdmission = shortIdle.requestJob(requiresModel: true);
    expect(
      shortIdle.completeJob(shortAdmission.handle),
      ResourceDecision.admit,
    );
    expect(
      shortIdle.observeIdle(const Duration(seconds: 5)),
      ResourceDecision.release,
    );
    expect(shortIdle.reloadNeeded, isTrue);
  });

  test('background defers release while a model job is admitted', () {
    final held = holdingAdmission();
    final controller = held.controller;
    expect(controller.enterBackground(), ResourceDecision.hold);
    expect(controller.state, ResourceState.background);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.queuedJobs, 1);

    // A repeated request cannot release under the same live job.
    expect(controller.enterBackground(), ResourceDecision.hold);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);

    expect(controller.completeJob(held.handle), ResourceDecision.release);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);
    expect(controller.queuedJobs, 0);
    expect(controller.enterBackground(), ResourceDecision.reloadNeeded);
  });

  test(
    'a deferred release blocks further dispatch until a fresh admission',
    () {
      final held = holdingAdmission();
      final controller = held.controller;
      expect(controller.canContinueModelJob(held.handle), isTrue);

      expect(controller.enterBackground(), ResourceDecision.hold);
      expect(controller.canContinueModelJob(held.handle), isFalse);
      expect(controller.returnToForeground(), ResourceDecision.hold);
      expect(controller.canContinueModelJob(held.handle), isFalse);

      expect(controller.completeJob(held.handle), ResourceDecision.release);
      expect(controller.canContinueModelJob(held.handle), isFalse);
      expect(controller.acknowledgeReload(), ResourceDecision.admit);
      expect(controller.canContinueModelJob(held.handle), isFalse);
      final next = controller.requestJob(requiresModel: true);
      expect(next.decision, ResourceDecision.admit);
      expect(controller.canContinueModelJob(next.handle), isTrue);
      final notModel = controller.requestJob(requiresModel: false);
      expect(controller.canContinueModelJob(notModel.handle), isFalse);
      expect(controller.canContinueModelJob(null), isFalse);
    },
  );

  test('deferred release waits for the last model admission out of order', () {
    final controller = ResourceController(config(maxQueuedJobs: 3));
    final modelA = controller.requestJob(requiresModel: true);
    final modelB = controller.requestJob(requiresModel: true);
    final plain = controller.requestJob(requiresModel: false);
    expect(controller.enterBackground(), ResourceDecision.hold);
    expect(controller.queuedJobs, 3);

    // Complete the newer non-model job and then model B before older model A.
    // Neither may release the reference while model A is still admitted.
    expect(controller.completeJob(plain.handle), ResourceDecision.admit);
    expect(controller.queuedJobs, 2);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.completeJob(modelB.handle), ResourceDecision.admit);
    expect(controller.queuedJobs, 1);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);

    expect(controller.completeJob(modelA.handle), ResourceDecision.release);
    expect(controller.queuedJobs, 0);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);
  });

  test('idle release is deferred while a model job is admitted', () {
    final held = holdingAdmission();
    final controller = held.controller;
    expect(
      controller.observeIdle(const Duration(seconds: 30)),
      ResourceDecision.hold,
    );
    expect(controller.queuedJobs, 1);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);
    expect(
      controller.observeIdle(const Duration(seconds: 90)),
      ResourceDecision.hold,
    );
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.completeJob(held.handle), ResourceDecision.release);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);
  });

  test('a pending release refuses new model jobs without extending the reference', () {
    final controller = ResourceController(config(maxQueuedJobs: 3));
    final model = controller.requestJob(requiresModel: true);
    expect(controller.enterBackground(), ResourceDecision.hold);
    expect(controller.returnToForeground(), ResourceDecision.hold);

    // Queue and budget refusals keep their precedence while release is pending.
    expect(
      () => controller.requestJob(
        requiresModel: true,
        observation: const ResourceObservation(hostMemoryBytes: 2000),
      ),
      throwsA(
        isA<ResourceException>().having(
          (e) => e.failure,
          'failure',
          ResourceFailure.budgetExceeded,
        ),
      ),
    );
    final refused = controller.requestJob(requiresModel: true);
    expect(refused.decision, ResourceDecision.hold);
    expect(refused.handle, isNull);
    expect(controller.queuedJobs, 1);
    expect(controller.holdsModelReference, isTrue);
    expect(controller.reloadNeeded, isFalse);

    // A job that does not need the model is unaffected by the pending release.
    final extra = controller.requestJob(requiresModel: false);
    expect(extra.decision, ResourceDecision.admit);
    expect(extra.handle, isNotNull);
    expect(controller.queuedJobs, 2);

    // The refused model job did not extend the reference: the original
    // completion still performs the deferred release.
    expect(controller.completeJob(model.handle), ResourceDecision.release);
    expect(controller.holdsModelReference, isFalse);
    expect(controller.reloadNeeded, isTrue);
    expect(
      controller.requestJob(requiresModel: true).decision,
      ResourceDecision.reloadNeeded,
    );
    expect(controller.queuedJobs, 1);
  });

  test('foreground and next model job report reload until acknowledgement', () {
    final held = holdingAdmission();
    final controller = held.controller;
    expect(controller.enterBackground(), ResourceDecision.hold);
    expect(controller.completeJob(held.handle), ResourceDecision.release);
    expect(controller.returnToForeground(), ResourceDecision.reloadNeeded);
    expect(controller.state, ResourceState.active);
    expect(controller.reloadNeeded, isTrue);

    final needsReload = controller.requestJob(requiresModel: true);
    expect(needsReload.decision, ResourceDecision.reloadNeeded);
    expect(needsReload.handle, isNull);
    expect(controller.queuedJobs, 0);
    // A job that does not need the model can still be admitted.
    final first = controller.requestJob(requiresModel: false);
    expect(first.decision, ResourceDecision.admit);
    final second = controller.requestJob(requiresModel: false);
    expect(second.decision, ResourceDecision.admit);
    expect(controller.queuedJobs, 2);

    expect(controller.acknowledgeReload(), ResourceDecision.admit);
    expect(controller.reloadNeeded, isFalse);
    expect(controller.holdsModelReference, isTrue);
    // Acknowledgement records the reload but does not clear queued jobs, so
    // the queue remains full at its configured maximum.
    expect(
      () => controller.requestJob(requiresModel: true),
      throwsA(
        isA<ResourceException>().having(
          (e) => e.failure,
          'failure',
          ResourceFailure.queueFull,
        ),
      ),
    );
    expect(controller.queuedJobs, 2);
    expect(controller.completeJob(first.handle), ResourceDecision.admit);
    expect(
      controller.requestJob(requiresModel: true).decision,
      ResourceDecision.admit,
    );
  });

  test(
    'reload acknowledgement fails closed in background or when not needed',
    () {
      final held = holdingAdmission();
      final controller = held.controller;
      expect(controller.acknowledgeReload, throwsA(isA<ResourceException>()));
      controller.enterBackground();
      expect(controller.acknowledgeReload, throwsA(isA<ResourceException>()));
      expect(controller.completeJob(held.handle), ResourceDecision.release);
      expect(controller.reloadNeeded, isTrue);
    },
  );

  test('handles are bound to admit decisions only', () {
    final controller = ResourceController(config());
    final admitted = controller.requestJob(requiresModel: true);
    expect(admitted.decision, ResourceDecision.admit);
    expect(admitted.handle, isNotNull);

    final pressured = controller.requestJob(
      requiresModel: true,
      observation: const ResourceObservation(thermal: AdvisoryThermal.critical),
    );
    expect(pressured.decision, ResourceDecision.retreat);
    expect(pressured.handle, isNull);
    expect(controller.queuedJobs, 1);

    // Release the reference so the next model job reports reload-needed.
    expect(controller.completeJob(admitted.handle), ResourceDecision.release);
    expect(controller.enterBackground(), ResourceDecision.reloadNeeded);
    expect(controller.returnToForeground(), ResourceDecision.reloadNeeded);
    final reload = controller.requestJob(requiresModel: true);
    expect(reload.decision, ResourceDecision.reloadNeeded);
    expect(reload.handle, isNull);
    expect(controller.queuedJobs, 0);
  });

  test(
    'foreign, repeated and null completions fail closed without mutation',
    () {
      final controller = ResourceController(config());
      final other = ResourceController(config());
      final model = controller.requestJob(requiresModel: true);
      final foreign = other.requestJob(requiresModel: true);

      void expectRejectedCompletion(ResourceJobHandle? handle) {
        expect(
          () => controller.completeJob(handle),
          throwsA(
            isA<ResourceException>()
                .having(
                  (e) => e.failure,
                  'failure',
                  ResourceFailure.invalidTransition,
                )
                .having((e) => e.attempted, 'attempted', 'completeJob'),
          ),
        );
      }

      // A handle from another controller and a null handle change nothing.
      expectRejectedCompletion(foreign.handle);
      expectRejectedCompletion(null);
      expect(controller.queuedJobs, 1);
      expect(controller.holdsModelReference, isTrue);
      expect(controller.reloadNeeded, isFalse);
      expect(controller.state, ResourceState.active);

      // The first completion succeeds; repeating it is stale and changes
      // nothing beyond the already-completed queue depth.
      expect(controller.completeJob(model.handle), ResourceDecision.admit);
      expect(controller.queuedJobs, 0);
      expectRejectedCompletion(model.handle);
      expect(controller.queuedJobs, 0);
      expect(controller.holdsModelReference, isTrue);
      expect(controller.reloadNeeded, isFalse);

      // A stale handle stays rejected after the reference is released.
      expect(controller.enterBackground(), ResourceDecision.release);
      expect(controller.holdsModelReference, isFalse);
      expect(controller.reloadNeeded, isTrue);
      expectRejectedCompletion(model.handle);
      expect(controller.holdsModelReference, isFalse);
      expect(controller.reloadNeeded, isTrue);
    },
  );

  test('exception labels only the failure, operation and state', () {
    final controller = ResourceController(config(maxQueuedJobs: 1))
      ..requestJob(requiresModel: true);
    try {
      controller.requestJob(requiresModel: false);
      fail('expected a refusal');
    } on ResourceException catch (e) {
      expect(e.failure, ResourceFailure.queueFull);
      expect(e.attempted, 'requestJob');
      expect(e.from, ResourceState.active);
      expect(
        e.toString(),
        'ResourceException(queueFull: requestJob from active)',
      );
    }
  });
}
