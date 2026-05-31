// Verifies the consent/data-minimization wiring in [dashboardDataProvider]:
// before reading any health data it must request authorization for EXACTLY the
// four signals it reflects on (sleepDuration, steps, hrv, restingHeartRate) and
// no others (Apple 5.1.2 / Google Play prominent-disclosure, MVP-SPEC.md §5).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/health/fake_health_repository.dart';
import 'package:wellbeing_companion/state/app_state.dart';

void main() {
  test('dashboardDataProvider requests authorization for exactly the four '
      'minimal signals before fetching', () async {
    final fake = FakeHealthRepository();
    final container = ProviderContainer(
      overrides: [
        healthRepositoryProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);

    // Resolve the provider (this runs the authorize-then-fetch path).
    await container.read(dashboardDataProvider.future);

    // Exactly one authorization request was made...
    expect(fake.authorizationRequests, hasLength(1));
    // ...for exactly the four minimal signals, and nothing else.
    expect(
      fake.authorizationRequests.single.toSet(),
      <HealthSignalType>{
        HealthSignalType.sleepDuration,
        HealthSignalType.steps,
        HealthSignalType.hrv,
        HealthSignalType.restingHeartRate,
      },
    );
    // Data minimization: never authorizes signals the provider doesn't read.
    expect(
      fake.authorizedSignals,
      isNot(contains(HealthSignalType.mood)),
    );
    expect(
      fake.authorizedSignals,
      isNot(contains(HealthSignalType.sleepRegularity)),
    );
    expect(
      fake.authorizedSignals,
      isNot(contains(HealthSignalType.circadianTiming)),
    );
  });
}
