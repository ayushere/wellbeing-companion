// Tests for [FakeHealthRepository].
//
// Covers the two behaviors the fake exists to guarantee for downstream code:
//  1. Seeding — samples can be supplied at construction and added afterward.
//  2. Fetch filtering — `fetch` returns only the requested signal type, only
//     within the inclusive [from]..[to] range, sorted ascending by timestamp.
//
// These tests double as an executable spec for the real
// [DeviceHealthRepository]: the filtering/ordering contract asserted here is
// exactly what the platform adapter must reproduce.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/health/fake_health_repository.dart';

void main() {
  // Fixed anchor so range math is deterministic and readable.
  final day0 = DateTime(2026, 5, 1, 8, 0); // May 1 08:00
  final day1 = DateTime(2026, 5, 2, 8, 0); // May 2 08:00
  final day2 = DateTime(2026, 5, 3, 8, 0); // May 3 08:00
  final day3 = DateTime(2026, 5, 4, 8, 0); // May 4 08:00

  HealthSample sample(
    HealthSignalType type,
    double value,
    DateTime ts,
  ) =>
      HealthSample(type: type, value: value, timestamp: ts);

  group('seeding', () {
    test('starts empty by default', () {
      final repo = FakeHealthRepository();
      expect(repo.sampleCount, 0);
      expect(repo.samples, isEmpty);
    });

    test('accepts initial samples at construction', () {
      final repo = FakeHealthRepository(
        initialSamples: [
          sample(HealthSignalType.steps, 8000, day0),
          sample(HealthSignalType.steps, 9000, day1),
        ],
      );
      expect(repo.sampleCount, 2);
    });

    test('initialSamples are copied defensively (no aliasing)', () {
      final source = [sample(HealthSignalType.steps, 8000, day0)];
      final repo = FakeHealthRepository(initialSamples: source);

      // Mutating the original list must not affect the repository.
      source.add(sample(HealthSignalType.steps, 9999, day1));

      expect(repo.sampleCount, 1);
    });

    test('seed adds a single sample', () {
      final repo = FakeHealthRepository();
      repo.seed(sample(HealthSignalType.hrv, 55, day0));
      expect(repo.sampleCount, 1);
      expect(repo.samples.single.value, 55);
    });

    test('seedAll adds multiple samples', () {
      final repo = FakeHealthRepository();
      repo.seedAll([
        sample(HealthSignalType.steps, 8000, day0),
        sample(HealthSignalType.steps, 8500, day1),
        sample(HealthSignalType.steps, 9000, day2),
      ]);
      expect(repo.sampleCount, 3);
    });

    test('samples getter is unmodifiable', () {
      final repo = FakeHealthRepository(
        initialSamples: [sample(HealthSignalType.steps, 8000, day0)],
      );
      expect(
        () => repo.samples.add(sample(HealthSignalType.steps, 1, day1)),
        throwsUnsupportedError,
      );
    });

    test('clear removes samples but keeps authorization state', () async {
      final repo = FakeHealthRepository();
      await repo.requestAuthorization([HealthSignalType.steps]);
      repo.seed(sample(HealthSignalType.steps, 8000, day0));

      repo.clear();

      expect(repo.sampleCount, 0);
      expect(repo.authorizedSignals, contains(HealthSignalType.steps));
    });

    test('reset clears samples and authorization state', () async {
      final repo = FakeHealthRepository();
      await repo.requestAuthorization([HealthSignalType.steps]);
      repo.seed(sample(HealthSignalType.steps, 8000, day0));

      repo.reset();

      expect(repo.sampleCount, 0);
      expect(repo.authorizedSignals, isEmpty);
      expect(repo.authorizationRequests, isEmpty);
    });
  });

  group('fetch — filtering by type', () {
    late FakeHealthRepository repo;

    setUp(() {
      repo = FakeHealthRepository(
        initialSamples: [
          sample(HealthSignalType.steps, 8000, day0),
          sample(HealthSignalType.steps, 9000, day1),
          sample(HealthSignalType.hrv, 55, day0),
          sample(HealthSignalType.hrv, 60, day1),
          sample(HealthSignalType.restingHeartRate, 58, day0),
        ],
      );
    });

    test('returns only samples of the requested type', () async {
      final result = await repo.fetch(HealthSignalType.steps, day0, day3);
      expect(result, hasLength(2));
      expect(
        result.every((s) => s.type == HealthSignalType.steps),
        isTrue,
      );
    });

    test('never leaks other signal types (data minimization)', () async {
      final result = await repo.fetch(HealthSignalType.hrv, day0, day3);
      expect(result.map((s) => s.type).toSet(), {HealthSignalType.hrv});
      expect(result.map((s) => s.value), containsAll(<double>[55, 60]));
    });

    test('returns empty list when no samples of that type exist', () async {
      final result = await repo.fetch(HealthSignalType.mood, day0, day3);
      expect(result, isEmpty);
    });
  });

  group('fetch — filtering by date range', () {
    late FakeHealthRepository repo;

    setUp(() {
      repo = FakeHealthRepository(
        initialSamples: [
          sample(HealthSignalType.steps, 1, day0),
          sample(HealthSignalType.steps, 2, day1),
          sample(HealthSignalType.steps, 3, day2),
          sample(HealthSignalType.steps, 4, day3),
        ],
      );
    });

    test('includes only samples within the range', () async {
      // Range day1..day2 should exclude day0 and day3.
      final result = await repo.fetch(HealthSignalType.steps, day1, day2);
      expect(result.map((s) => s.value), [2, 3]);
    });

    test('range bounds are inclusive on both ends', () async {
      // Exact-boundary timestamps (day0 and day3) must be included.
      final result = await repo.fetch(HealthSignalType.steps, day0, day3);
      expect(result.map((s) => s.value), [1, 2, 3, 4]);
    });

    test('includes a sample whose timestamp equals "from" exactly', () async {
      final result = await repo.fetch(HealthSignalType.steps, day1, day3);
      expect(result.first.value, 2); // day1 boundary included
    });

    test('includes a sample whose timestamp equals "to" exactly', () async {
      final result = await repo.fetch(HealthSignalType.steps, day0, day2);
      expect(result.last.value, 3); // day2 boundary included
    });

    test('returns empty list when range contains no samples', () async {
      final before = DateTime(2026, 4, 1);
      final beforeEnd = DateTime(2026, 4, 30);
      final result = await repo.fetch(HealthSignalType.steps, before, beforeEnd);
      expect(result, isEmpty);
    });

    test('handles a zero-width range (from == to) on a boundary', () async {
      final result = await repo.fetch(HealthSignalType.steps, day1, day1);
      expect(result.map((s) => s.value), [2]);
    });
  });

  group('fetch — ordering', () {
    test('returns samples sorted ascending by timestamp', () async {
      // Seed deliberately out of chronological order.
      final repo = FakeHealthRepository(
        initialSamples: [
          sample(HealthSignalType.steps, 3, day2),
          sample(HealthSignalType.steps, 1, day0),
          sample(HealthSignalType.steps, 4, day3),
          sample(HealthSignalType.steps, 2, day1),
        ],
      );

      final result = await repo.fetch(HealthSignalType.steps, day0, day3);

      final timestamps = result.map((s) => s.timestamp).toList();
      final sorted = [...timestamps]..sort();
      expect(timestamps, sorted);
      expect(result.map((s) => s.value), [1, 2, 3, 4]);
    });

    test('combines type filter, range filter, and ordering together',
        () async {
      final repo = FakeHealthRepository(
        initialSamples: [
          sample(HealthSignalType.steps, 30, day2),
          sample(HealthSignalType.hrv, 99, day1), // wrong type
          sample(HealthSignalType.steps, 10, day0),
          sample(HealthSignalType.steps, 40, day3), // out of range below
          sample(HealthSignalType.steps, 20, day1),
        ],
      );

      // type=steps, range day0..day2 => values 10,20,30 in ascending order.
      final result = await repo.fetch(HealthSignalType.steps, day0, day2);
      expect(result.map((s) => s.value), [10, 20, 30]);
    });
  });

  group('authorization (fake semantics)', () {
    test('grants by default and records requested signals', () async {
      final repo = FakeHealthRepository();
      final granted =
          await repo.requestAuthorization([HealthSignalType.steps]);

      expect(granted, isTrue);
      expect(repo.authorizedSignals, {HealthSignalType.steps});
    });

    test('returns false and records nothing as authorized when denied',
        () async {
      final repo = FakeHealthRepository(grantAuthorization: false);
      final granted =
          await repo.requestAuthorization([HealthSignalType.steps]);

      expect(granted, isFalse);
      expect(repo.authorizedSignals, isEmpty);
      // The request itself is still recorded for inspection.
      expect(repo.authorizationRequests, hasLength(1));
      expect(repo.authorizationRequests.single, [HealthSignalType.steps]);
    });

    test('records each authorization request in call order', () async {
      final repo = FakeHealthRepository();
      await repo.requestAuthorization([HealthSignalType.steps]);
      await repo.requestAuthorization(
        [HealthSignalType.hrv, HealthSignalType.restingHeartRate],
      );

      expect(repo.authorizationRequests, [
        [HealthSignalType.steps],
        [HealthSignalType.hrv, HealthSignalType.restingHeartRate],
      ]);
      expect(repo.authorizedSignals, {
        HealthSignalType.steps,
        HealthSignalType.hrv,
        HealthSignalType.restingHeartRate,
      });
    });

    test('authorizationRequests view is unmodifiable', () async {
      final repo = FakeHealthRepository();
      await repo.requestAuthorization([HealthSignalType.steps]);
      expect(
        () => repo.authorizationRequests.add([HealthSignalType.mood]),
        throwsUnsupportedError,
      );
    });
  });
}
