// Tests for [DeviceHealthRepository] — the real platform-backed adapter.
//
// DEVICE VALIDATION PENDING: the HealthKit / Health Connect calls cannot run in
// a pure-Dart unit test (no Xcode / Android Studio toolchain in this
// environment, and the underlying `MethodChannel` has no host). So these tests
// cover the two things that ARE pure and verifiable without a device:
//
//   1. The PURE signal -> platform-type mapping helper
//      [DeviceHealthRepository.platformTypesFor] — data minimization (one signal
//      maps to its minimal read type[s]) and the platform split for HRV
//      (SDNN on iOS, RMSSD on Android). Derived signals (sleepRegularity,
//      circadianTiming) and the self-logged signal (mood) must be rejected:
//      they are NEVER read from the platform store.
//
//   2. The consent precondition: [fetch] must refuse (throw [StateError]) before
//      [requestAuthorization] has granted access for that signal — no silent
//      reads without consent (MVP-SPEC.md §5).
//
// The fetch/ordering/range contract that the device read must reproduce is
// asserted as an executable spec in fake_health_repository_test.dart.

import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/health/health_repository_adapter.dart';

void main() {
  group('platformTypesFor — data-minimized signal mapping', () {
    test('steps -> [STEPS] on both platforms', () {
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.steps,
          isIOS: true,
        ),
        [HealthDataType.STEPS],
      );
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.steps,
          isIOS: false,
        ),
        [HealthDataType.STEPS],
      );
    });

    test('restingHeartRate -> [RESTING_HEART_RATE] on both platforms', () {
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.restingHeartRate,
          isIOS: true,
        ),
        [HealthDataType.RESTING_HEART_RATE],
      );
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.restingHeartRate,
          isIOS: false,
        ),
        [HealthDataType.RESTING_HEART_RATE],
      );
    });

    test('sleepDuration -> [SLEEP_ASLEEP] on both platforms', () {
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.sleepDuration,
          isIOS: true,
        ),
        [HealthDataType.SLEEP_ASLEEP],
      );
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.sleepDuration,
          isIOS: false,
        ),
        [HealthDataType.SLEEP_ASLEEP],
      );
    });

    test('hrv maps to SDNN on iOS and RMSSD on Android (platform split)', () {
      // iOS HealthKit exposes SDNN; Android Health Connect exposes RMSSD.
      // Confirmed against package:health 13.3.1 dataTypeKeysIOS /
      // dataTypeKeysAndroid.
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.hrv,
          isIOS: true,
        ),
        [HealthDataType.HEART_RATE_VARIABILITY_SDNN],
      );
      expect(
        DeviceHealthRepository.platformTypesFor(
          HealthSignalType.hrv,
          isIOS: false,
        ),
        [HealthDataType.HEART_RATE_VARIABILITY_RMSSD],
      );
    });

    test('each mapped signal resolves to a type available on that platform', () {
      // Guards against a future edit pointing a signal at a type the platform
      // does not actually expose.
      for (final isIOS in [true, false]) {
        final available = isIOS ? dataTypeKeysIOS : dataTypeKeysAndroid;
        for (final signal in [
          HealthSignalType.steps,
          HealthSignalType.restingHeartRate,
          HealthSignalType.sleepDuration,
          HealthSignalType.hrv,
        ]) {
          final mapped =
              DeviceHealthRepository.platformTypesFor(signal, isIOS: isIOS);
          expect(mapped, isNotEmpty);
          for (final t in mapped) {
            expect(
              available.contains(t),
              isTrue,
              reason: '$signal -> $t must be available on '
                  '${isIOS ? "iOS" : "Android"}',
            );
          }
        }
      }
    });

    test('sleepRegularity is derived locally — never a platform read type', () {
      expect(
        () => DeviceHealthRepository.platformTypesFor(
          HealthSignalType.sleepRegularity,
          isIOS: true,
        ),
        throwsArgumentError,
      );
    });

    test('circadianTiming is derived locally — never a platform read type', () {
      expect(
        () => DeviceHealthRepository.platformTypesFor(
          HealthSignalType.circadianTiming,
          isIOS: false,
        ),
        throwsArgumentError,
      );
    });

    test('mood is self-logged — never read from the platform store', () {
      expect(
        () => DeviceHealthRepository.platformTypesFor(
          HealthSignalType.mood,
          isIOS: true,
        ),
        throwsArgumentError,
      );
    });
  });

  group('consent precondition', () {
    test('fetch throws StateError before authorization is granted', () {
      final repo = DeviceHealthRepository(isIOSOverride: true);
      expect(
        () => repo.fetch(
          HealthSignalType.steps,
          DateTime(2026, 5, 1),
          DateTime(2026, 5, 2),
        ),
        throwsStateError,
      );
    });

    test('fetch of a self-logged signal is an ArgumentError, not a read', () {
      // mood must never hit the platform store regardless of auth state.
      final repo = DeviceHealthRepository(isIOSOverride: true);
      expect(
        () => repo.fetch(
          HealthSignalType.mood,
          DateTime(2026, 5, 1),
          DateTime(2026, 5, 2),
        ),
        throwsArgumentError,
      );
    });

    test('fetch of a derived signal is an ArgumentError, not a read', () {
      final repo = DeviceHealthRepository(isIOSOverride: true);
      expect(
        () => repo.fetch(
          HealthSignalType.sleepRegularity,
          DateTime(2026, 5, 1),
          DateTime(2026, 5, 2),
        ),
        throwsArgumentError,
      );
    });
  });
}
