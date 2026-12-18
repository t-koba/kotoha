part of '../main.dart';

/// Snapshot plus mutation watchers for one guarded workspace replacement.
///
/// One auto-dismiss notice channel: a message, its dismissal timer and a
/// generation so an outcome from an earlier attempt cannot replace or clear
/// feedback belonging to a newer one. Unguarded channels (draft save,
/// source import) use the holder's current generation at the call site, so
/// the guard always passes; guarded channels (restore, backup) increment the
/// generation per attempt and pass it through. The holder takes mounted and
/// setState entry points from the owning state so the timing semantics stay
/// in one place.
class _TimedNotice {
  String? message;
  Timer? timer;
  int generation = 0;

  int nextGeneration() => ++generation;

  bool isCurrent(int value) => value == generation;

  void clear(
    int generation, {
    required bool Function() isMounted,
    required void Function(void Function()) markDirty,
  }) {
    if (!isMounted() || !isCurrent(generation)) return;
    timer?.cancel();
    timer = null;
    if (message != null) {
      markDirty(() {
        message = null;
      });
    }
  }

  void show(
    String text,
    int generation, {
    required bool Function() isMounted,
    required void Function(void Function()) markDirty,
  }) {
    if (!isMounted() || !isCurrent(generation)) return;
    clear(generation, isMounted: isMounted, markDirty: markDirty);
    if (!isMounted()) return;
    markDirty(() {
      message = text;
    });
    timer = Timer(const Duration(seconds: 4), () {
      timer = null;
      if (!isMounted() || !isCurrent(generation)) return;
      markDirty(() {
        message = null;
      });
    });
  }

  void dispose() {
    timer?.cancel();
    timer = null;
  }
}

/// One auto-dismiss notice banner shared by the four notice channels.
class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.message, required this.textKey});

  final String message;
  final Key textKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        container: true,
        liveRegion: true,
        label: message,
        excludeSemantics: true,
        child: Text(message, key: textKey),
      ),
    );
  }
}

/// Both restore routes capture this while their decoding/authentication is in
/// flight. The guard owns the draft snapshot, the mutation counter and the
/// controller watchers; routes keep their lock, notice channel, disclosures
/// and error mapping.
class _RestoreGuard {
  _RestoreGuard(this.before, this.mutationsBefore, this.watchers);

  final TextWorkspaceDraft before;
  final int mutationsBefore;
  final List<({_DraftController controller, VoidCallback listener})> watchers;
}
