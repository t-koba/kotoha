import 'model_runtime_grant.dart';

/// Job states of design §10.3. Terminal states fix the outcome. A failed
/// native release retains its pin even though no more results can arrive.
enum JobState {
  preparing,
  waiting,
  running,
  paused,
  cancelRequested,
  succeeded,
  cancelled,
  failed;

  bool get isTerminal =>
      this == JobState.succeeded ||
      this == JobState.cancelled ||
      this == JobState.failed;
}

/// Classification of a refused lifecycle operation. Deliberately carries no
/// path, provider, digest, content or engine detail.
enum JobLifecycleFailure { invalidTransition }

/// A refused transition. [from] and [attempted] name only states and the
/// caller-supplied operation label, never content or external identifiers.
class JobLifecycleException implements Exception {
  const JobLifecycleException(this.failure, this.from, this.attempted);

  final JobLifecycleFailure failure;
  final JobState from;
  final String attempted;

  @override
  String toString() =>
      'JobLifecycleException(${failure.name}: $attempted from ${from.name})';
}

/// In-memory job state machine over one authorized runtime grant.
///
/// Construction exclusively claims a [ModelRuntimeGrant], which already
/// binds current use consent and pins the exact installed model. The caller
/// cannot reuse or release that grant after the claim. Entering a
/// running state rechecks the live consent binding; the grant remains held
/// through cooperative cancellation and is released only at terminal
/// teardown. This makes design §7.5's deletion/reference boundary checkable
/// without treating a declaration-only gate as engine authorization.
///
/// Cancellation is cooperative (design §10.2): [requestCancel] records the
/// request and keeps the grant until [confirmCancelled] confirms termination.
/// This state machine never reads a file, invokes an engine, uses networking or
/// persistence, or claims support, availability, rights or output quality.
final class JobLifecycle {
  JobLifecycle(ModelRuntimeGrant grant)
    : _runtimeLease = grant.claimForJob(),
      pinnedDigest = grant.manifestDigest;

  final ModelRuntimeJobLease _runtimeLease;

  /// The exact installed digest identity pinned by the grant. A later registry
  /// switch never changes what this job holds.
  final String pinnedDigest;

  JobState _state = JobState.preparing;

  JobState get state => _state;
  bool get isTerminal => _state.isTerminal;

  /// Whether the job still owns its runtime grant and content lease.
  bool get holdsLease => _runtimeLease.isOpen;

  void toWaiting() => _transition(
    JobState.waiting,
    'toWaiting',
    const <JobState>{JobState.preparing},
  );

  /// Starts a waiting job, or resumes a paused one.
  void toRunning() => _transition(
    JobState.running,
    'toRunning',
    const <JobState>{JobState.waiting, JobState.paused},
    beforeCommit: _runtimeLease.requireCurrent,
  );

  void toPaused() => _transition(JobState.paused, 'toPaused', const <JobState>{
    JobState.running,
  });

  /// Requests cancellation cooperatively; the pin is kept until
  /// [confirmCancelled] confirms termination and resource release.
  void requestCancel() =>
      _transition(JobState.cancelRequested, 'requestCancel', const <JobState>{
        JobState.preparing,
        JobState.waiting,
        JobState.running,
        JobState.paused,
      });

  void confirmCancelled() => _transition(
    JobState.cancelled,
    'confirmCancelled',
    const <JobState>{JobState.cancelRequested},
  );

  void succeed() => _transition(JobState.succeeded, 'succeed', const <JobState>{
    JobState.running,
  });

  /// The job failed and its native owner could not confirm release. This
  /// takes precedence over cancellation and all ordinary job errors.
  void releaseFailed() {
    if (_state != JobState.running && _state != JobState.cancelRequested) {
      throw JobLifecycleException(
        JobLifecycleFailure.invalidTransition,
        _state,
        'releaseFailed',
      );
    }
    _runtimeLease.retainFailedRelease();
    _state = JobState.failed;
  }

  /// Ordinary failure with no outstanding native ownership.
  void fail() => _transition(JobState.failed, 'fail', const <JobState>{
    JobState.preparing,
    JobState.waiting,
    JobState.running,
    JobState.paused,
    JobState.cancelRequested,
  });

  void _transition(
    JobState next,
    String op,
    Set<JobState> allowed, {
    void Function()? beforeCommit,
  }) {
    if (!allowed.contains(_state)) {
      throw JobLifecycleException(
        JobLifecycleFailure.invalidTransition,
        _state,
        op,
      );
    }
    beforeCommit?.call();
    _state = next;
    if (next.isTerminal) _runtimeLease.release();
  }
}
