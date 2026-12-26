// Pure contract glue: no memory measurement, sensors, timers, I/O, channels,
// widgets or networking. The controller is injected; every decision reported
// here is a decision it returned, never a claim about bytes or a model.
import 'dart:ui' show AppLifecycleState;

import 'resource_controller.dart';

/// Maps caller-reported Flutter lifecycle states to the resource controller.
///
/// This is a contract integration, not F34 closure: no engine or model is
/// loaded by this bridge and no platform capability is implied. `resumed` reports
/// a return to the foreground; the true background states `paused`, `hidden`
/// and `detached` report a background transition. `inactive` and any state not
/// known to this bridge are no-ops because a view can still be visible.
///
/// The installed Flutter SDK (3.47.9) provides `hidden` (added in Flutter
/// 3.13); older SDKs do not have that enum value. Only values present in the
/// installed SDK are referenced here.
class LifecycleResourceBridge {
  const LifecycleResourceBridge(this._controller);

  final ResourceController _controller;

  /// Reports the controller's decision, or null when the state is a no-op and
  /// the controller was not called.
  ResourceDecision? onLifecycleChange(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      return _controller.returnToForeground();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      return _controller.enterBackground();
    }
    // `inactive` and any state unknown to this SDK version are no-ops.
    return null;
  }
}
