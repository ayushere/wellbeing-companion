// In-memory fake implementation of [HealthRepository].
//
// Pure Dart, null-safe, NO Flutter imports and NO platform imports. This file
// MUST stay compilable without `package:health` or any HealthKit / Health
// Connect dependency so the rest of the app (derived-metrics engine, context
// builder, safety layer) can be exercised in unit tests and on the desktop/web
// targets before device tooling is installed.
//
// Purpose:
//  * Tests: seed synthetic [HealthSample]s and assert downstream behavior.
//  * Pre-tooling dev: run the full app logic against deterministic fake data.
//
// This is a fake, not a mock: it actually stores samples and filters them the
// same way the real [DeviceHealthRepository] is contracted to (inclusive date
// range, ascending by timestamp, data minimization — only the requested type is
// ever returned). Keeping the filtering semantics identical here means a test
// that passes against the fake encodes the contract the real adapter must meet.

import 'package:wellbeing_companion/domain/health_repository.dart';
import 'package:wellbeing_companion/domain/models.dart';

/// An in-memory [HealthRepository] backed by a seedable list of samples.
///
/// Authorization is simulated: [requestAuthorization] records the requested
/// signals and returns [grantAuthorization]. By design [fetch] does NOT block on
/// authorization — the fake's job is to make data-shaping behavior (filtering,
/// ordering) easy to assert in isolation. Tests that care about the
/// authorization gate can inspect [authorizedSignals] / [authorizationRequests]
/// directly.
class FakeHealthRepository implements HealthRepository {
  /// Creates a fake repository.
  ///
  /// [initialSamples] are seeded immediately (defensively copied).
  /// [grantAuthorization] controls what [requestAuthorization] returns; flip it
  /// to false to simulate a user who declined the permission prompt.
  FakeHealthRepository({
    List<HealthSample>? initialSamples,
    this.grantAuthorization = true,
  }) : _samples = <HealthSample>[...?initialSamples];

  /// Backing store. Kept private; callers mutate it only through [seed],
  /// [seedAll], and [clear] so invariants stay in one place.
  final List<HealthSample> _samples;

  /// What [requestAuthorization] returns. Mutable so a test can grant access,
  /// fetch, then revoke and re-check behavior without building a new instance.
  bool grantAuthorization;

  /// The union of every signal ever passed to [requestAuthorization] while
  /// [grantAuthorization] was true. Lets tests assert data-minimization (the
  /// caller only ever asked for the signals it needs).
  final Set<HealthSignalType> _authorizedSignals = <HealthSignalType>{};

  /// One entry per [requestAuthorization] call, in call order, regardless of
  /// outcome. Each entry is a defensive copy of the requested list. Useful for
  /// asserting the exact authorization requests the app made.
  final List<List<HealthSignalType>> _authorizationRequests =
      <List<HealthSignalType>>[];

  /// Read-only view of signals authorized so far (see [_authorizedSignals]).
  Set<HealthSignalType> get authorizedSignals =>
      Set<HealthSignalType>.unmodifiable(_authorizedSignals);

  /// Read-only view of the recorded authorization requests, in call order.
  List<List<HealthSignalType>> get authorizationRequests =>
      List<List<HealthSignalType>>.unmodifiable(
        _authorizationRequests.map(List<HealthSignalType>.unmodifiable),
      );

  /// Read-only view of every stored sample (insertion order, not sorted).
  List<HealthSample> get samples => List<HealthSample>.unmodifiable(_samples);

  /// Total number of stored samples.
  int get sampleCount => _samples.length;

  /// Adds a single [sample] to the store.
  void seed(HealthSample sample) => _samples.add(sample);

  /// Adds many [samples] to the store (defensively copied).
  void seedAll(Iterable<HealthSample> samples) => _samples.addAll(samples);

  /// Removes all stored samples. Authorization state is left untouched — use
  /// [reset] to clear everything.
  void clear() => _samples.clear();

  /// Clears stored samples AND all recorded authorization state, returning the
  /// fake to its just-constructed condition (apart from [grantAuthorization],
  /// which is left as-is).
  void reset() {
    _samples.clear();
    _authorizedSignals.clear();
    _authorizationRequests.clear();
  }

  @override
  Future<bool> requestAuthorization(List<HealthSignalType> signals) async {
    // Record the request verbatim (data-minimization assertions depend on the
    // exact set the caller asked for).
    _authorizationRequests.add(List<HealthSignalType>.of(signals));
    if (grantAuthorization) {
      _authorizedSignals.addAll(signals);
    }
    return grantAuthorization;
  }

  @override
  Future<List<HealthSample>> fetch(
    HealthSignalType type,
    DateTime from,
    DateTime to,
  ) async {
    // Data minimization: only samples of the requested [type] are ever
    // returned — never any other signal the caller did not ask for.
    final matches = _samples.where((s) {
      if (s.type != type) return false;
      // Inclusive range: from <= timestamp <= to.
      final ts = s.timestamp;
      final afterStart = !ts.isBefore(from); // ts >= from
      final beforeEnd = !ts.isAfter(to); // ts <= to
      return afterStart && beforeEnd;
    }).toList()
      // Contract: ascending by timestamp.
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return matches;
  }
}
