// Contract tests only: these construct a controller and the pure bridge, never
// a widget or a binding. No memory, sensor, engine or model behaviour is
// asserted here. `hidden` exists in the installed Flutter SDK (3.47.9).
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoha/lifecycle_resource_bridge.dart';
import 'package:kotoha/resource_controller.dart';

ResourceConfig _config() => ResourceConfig(
  hostMemoryBudgetBytes: 1024,
  acceleratorMemoryBudgetBytes: 512,
  maxQueuedJobs: 2,
  idleDuration: const Duration(seconds: 30),
  qualityPolicy: 'balanced-v1',
);

/// Counts calls so a no-op can be distinguished from a controller decision.
class _CountingController extends ResourceController {
  _CountingController() : super(_config());

  int foregroundCalls = 0;
  int backgroundCalls = 0;

  @override
  ResourceDecision returnToForeground() {
    foregroundCalls++;
    return super.returnToForeground();
  }

  @override
  ResourceDecision enterBackground() {
    backgroundCalls++;
    return super.enterBackground();
  }
}

void main() {
  group('LifecycleResourceBridge', () {
    test('resumed reports a return to the foreground', () {
      final controller = _CountingController();
      final bridge = LifecycleResourceBridge(controller);

      expect(
        bridge.onLifecycleChange(AppLifecycleState.resumed),
        ResourceDecision.admit,
      );
      expect(controller.foregroundCalls, 1);
      expect(controller.backgroundCalls, 0);
      expect(controller.state, ResourceState.active);
    });

    test('paused reports the background transition', () {
      final controller = _CountingController();
      final bridge = LifecycleResourceBridge(controller);

      expect(
        bridge.onLifecycleChange(AppLifecycleState.paused),
        ResourceDecision.hold,
      );
      expect(controller.backgroundCalls, 1);
      expect(controller.foregroundCalls, 0);
      expect(controller.state, ResourceState.background);
    });

    test('hidden reports the background transition', () {
      final controller = _CountingController();
      final bridge = LifecycleResourceBridge(controller);

      expect(
        bridge.onLifecycleChange(AppLifecycleState.hidden),
        ResourceDecision.hold,
      );
      expect(controller.backgroundCalls, 1);
      expect(controller.foregroundCalls, 0);
      expect(controller.state, ResourceState.background);
    });

    test('detached reports the background transition', () {
      final controller = _CountingController();
      final bridge = LifecycleResourceBridge(controller);

      expect(
        bridge.onLifecycleChange(AppLifecycleState.detached),
        ResourceDecision.hold,
      );
      expect(controller.backgroundCalls, 1);
      expect(controller.foregroundCalls, 0);
      expect(controller.state, ResourceState.background);
    });

    test('inactive is a no-op in either state', () {
      final controller = _CountingController();
      final bridge = LifecycleResourceBridge(controller);

      expect(bridge.onLifecycleChange(AppLifecycleState.inactive), isNull);
      expect(controller.foregroundCalls, 0);
      expect(controller.backgroundCalls, 0);
      expect(controller.state, ResourceState.active);

      bridge.onLifecycleChange(AppLifecycleState.paused);
      expect(bridge.onLifecycleChange(AppLifecycleState.inactive), isNull);
      expect(controller.backgroundCalls, 1);
      expect(controller.foregroundCalls, 0);
      expect(controller.state, ResourceState.background);
    });

    test('decisions from the controller are relayed unchanged', () {
      final controller = ResourceController(_config());
      final bridge = LifecycleResourceBridge(controller);
      final admission = controller.requestJob(requiresModel: true);
      expect(admission.decision, ResourceDecision.admit);
      // A model reference remains held after its job completes; only then can
      // a background transition release it without stranding a live job.
      expect(controller.completeJob(admission.handle), ResourceDecision.admit);

      expect(
        bridge.onLifecycleChange(AppLifecycleState.paused),
        ResourceDecision.release,
      );
      expect(controller.holdsModelReference, isFalse);
      expect(controller.reloadNeeded, isTrue);

      expect(
        bridge.onLifecycleChange(AppLifecycleState.resumed),
        ResourceDecision.reloadNeeded,
      );
      expect(
        bridge.onLifecycleChange(AppLifecycleState.hidden),
        ResourceDecision.reloadNeeded,
      );
      expect(
        bridge.onLifecycleChange(AppLifecycleState.paused),
        ResourceDecision.reloadNeeded,
      );

      final noReference = ResourceController(_config());
      expect(
        LifecycleResourceBridge(noReference)
            .onLifecycleChange(AppLifecycleState.detached),
        ResourceDecision.hold,
      );
    });
  });
}
