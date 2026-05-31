// Unit tests for the deterministic derived-metrics engine.
//
// Every assertion is known-input/known-output: synthetic samples are chosen so
// the expected statistic is hand-computable, which is exactly what the
// open-source eval suite (MVP-SPEC.md §7) needs to pin reproducible behavior.
//
// Sample-encoding conventions under test (see metrics_engine.dart header):
//  * sleepDuration  : timestamp = sleep ONSET; value = duration in minutes.
//  * circadianTiming: value = onset minutes-after-midnight (0..1439).
//  * steps          : value summed per day.
//  * hrv / restingHeartRate / mood : value averaged per day.
//
// Sleep-onset anchoring: pre-noon onsets are shifted +1440 so a 23:00 and a
// 01:00 bedtime sit ~120 min apart rather than ~22h apart on a naive clock.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/metrics/metrics_engine.dart';

/// Convenience builder for a sleep-onset sample (onset = [timestamp]).
HealthSample _sleep(DateTime onset, {double durationMinutes = 480}) =>
    HealthSample(
      type: HealthSignalType.sleepDuration,
      value: durationMinutes,
      timestamp: onset,
    );

/// Convenience builder for a steps sample on [ts].
HealthSample _steps(DateTime ts, double count) =>
    HealthSample(type: HealthSignalType.steps, value: count, timestamp: ts);

/// Convenience builder for an HRV sample on [ts].
HealthSample _hrv(DateTime ts, double ms) =>
    HealthSample(type: HealthSignalType.hrv, value: ms, timestamp: ts);

/// Convenience builder for a circadianTiming sample (onset minutes-after-mid).
HealthSample _circadian(DateTime ts, double minutesAfterMidnight) =>
    HealthSample(
      type: HealthSignalType.circadianTiming,
      value: minutesAfterMidnight,
      timestamp: ts,
    );

void main() {
  group('computeDailyMetrics', () {
    test('returns empty list for empty input (never throws)', () {
      expect(computeDailyMetrics(const <HealthSample>[]), isEmpty);
    });

    test('groups by calendar day and reduces each signal correctly', () {
      // Day A (Jan 1): steps 3000 + 2000 = 5000; hrv 50; onset 22:00 (1320).
      // Day B (Jan 2): steps 6000;                       onset 23:00 (1380).
      // Window median onset = median(1320, 1380) = 1350.
      //   Day A drift = 1320 - 1350 = -30; Day B drift = 1380 - 1350 = +30.
      final samples = <HealthSample>[
        _steps(DateTime(2026, 1, 1, 9), 3000),
        _steps(DateTime(2026, 1, 1, 18), 2000),
        _hrv(DateTime(2026, 1, 1, 3), 50),
        _sleep(DateTime(2026, 1, 1, 22)),
        _steps(DateTime(2026, 1, 2, 12), 6000),
        _sleep(DateTime(2026, 1, 2, 23)),
      ];

      final daily = computeDailyMetrics(samples);

      expect(daily, hasLength(2));
      // Sorted ascending by date.
      expect(daily[0].date, DateTime(2026, 1, 1));
      expect(daily[1].date, DateTime(2026, 1, 2));

      final dayA = daily[0];
      expect(dayA.stepCount, 5000);
      expect(dayA.hrvMs, 50);
      expect(dayA.moodScore, isNull);
      // Only one onset on the day -> within-day variability undefined.
      expect(dayA.sleepVariability, isNull);
      expect(dayA.circadianDriftMinutes, closeTo(-30, 1e-9));

      final dayB = daily[1];
      expect(dayB.stepCount, 6000);
      expect(dayB.hrvMs, isNull);
      expect(dayB.sleepVariability, isNull);
      expect(dayB.circadianDriftMinutes, closeTo(30, 1e-9));
    });

    test('single sample produces one day with that lone metric', () {
      final daily =
          computeDailyMetrics(<HealthSample>[_steps(DateTime(2026, 3, 4, 10), 7500)]);
      expect(daily, hasLength(1));
      expect(daily.single.date, DateTime(2026, 3, 4));
      expect(daily.single.stepCount, 7500);
      expect(daily.single.hasAnyMetric, isTrue);
      // No norm to compare against from a single sleep-less day.
      expect(daily.single.circadianDriftMinutes, isNull);
    });

    test('within-day sleep variability uses anchored onset std-dev', () {
      // Two sleep segments on the same calendar day: a 13:00 nap (780) and a
      // 23:00 night onset (1380). pop std-dev = |1380-780|/2 = 300.
      final daily = computeDailyMetrics(<HealthSample>[
        _sleep(DateTime(2026, 2, 1, 13)),
        _sleep(DateTime(2026, 2, 1, 23)),
        // A second day so a circadian norm exists (not asserted here).
        _sleep(DateTime(2026, 2, 2, 23)),
      ]);
      final feb1 = daily.firstWhere((d) => d.date == DateTime(2026, 2, 1));
      expect(feb1.sleepVariability, closeTo(300, 1e-9));
    });
  });

  group('sleepVariability', () {
    test('null for empty input', () {
      expect(sleepVariability(const <HealthSample>[]), isNull);
    });

    test('null for a single onset (variability undefined)', () {
      expect(
        sleepVariability(<HealthSample>[_sleep(DateTime(2026, 1, 1, 23))]),
        isNull,
      );
    });

    test('zero when bedtimes are identical', () {
      final v = sleepVariability(<HealthSample>[
        _sleep(DateTime(2026, 1, 1, 23)),
        _sleep(DateTime(2026, 1, 2, 23)),
      ]);
      expect(v, closeTo(0, 1e-9));
    });

    test('known std-dev across an anchored midnight boundary', () {
      // 23:00 -> 1380 (no anchor); 01:00 -> 60 -> anchored 1500.
      // mean 1440, deviations +/-60 -> pop std-dev = 60.
      final v = sleepVariability(<HealthSample>[
        _sleep(DateTime(2026, 1, 1, 23)),
        _sleep(DateTime(2026, 1, 2, 1)),
      ]);
      expect(v, closeTo(60, 1e-9));
    });

    test('reads onset from circadianTiming values too', () {
      // 1320 and 1380 minutes-after-midnight (both evening, no anchor).
      // mean 1350, deviations +/-30 -> pop std-dev = 30.
      final v = sleepVariability(<HealthSample>[
        _circadian(DateTime(2026, 1, 1, 22), 1320),
        _circadian(DateTime(2026, 1, 2, 23), 1380),
      ]);
      expect(v, closeTo(30, 1e-9));
    });
  });

  group('circadianDriftMinutes', () {
    test('null when fewer than two distinct sleep days', () {
      expect(circadianDriftMinutes(const <HealthSample>[]), isNull);
      expect(
        circadianDriftMinutes(<HealthSample>[_sleep(DateTime(2026, 1, 1, 23))]),
        isNull,
      );
    });

    test('positive drift when bedtime moves later (even day count)', () {
      // Days 1-2 at 22:00 (1320); days 3-4 at 23:00 (1380).
      // earlier median 1320, later median 1380 -> drift +60.
      final drift = circadianDriftMinutes(<HealthSample>[
        _sleep(DateTime(2026, 1, 1, 22)),
        _sleep(DateTime(2026, 1, 2, 22)),
        _sleep(DateTime(2026, 1, 3, 23)),
        _sleep(DateTime(2026, 1, 4, 23)),
      ]);
      expect(drift, closeTo(60, 1e-9));
    });

    test('negative drift when bedtime moves earlier', () {
      // Days 1-2 at 23:00 (1380); days 3-4 at 22:00 (1320) -> drift -60.
      final drift = circadianDriftMinutes(<HealthSample>[
        _sleep(DateTime(2026, 1, 1, 23)),
        _sleep(DateTime(2026, 1, 2, 23)),
        _sleep(DateTime(2026, 1, 3, 22)),
        _sleep(DateTime(2026, 1, 4, 22)),
      ]);
      expect(drift, closeTo(-60, 1e-9));
    });

    test('odd day count excludes the middle day symmetrically', () {
      // 22:00 (1320), 22:30 (1350 middle, excluded), 23:00 (1380) -> drift +60.
      final drift = circadianDriftMinutes(<HealthSample>[
        _sleep(DateTime(2026, 1, 1, 22)),
        _sleep(DateTime(2026, 1, 2, 22, 30)),
        _sleep(DateTime(2026, 1, 3, 23)),
      ]);
      expect(drift, closeTo(60, 1e-9));
    });

    test('steady bedtimes yield zero drift', () {
      final drift = circadianDriftMinutes(<HealthSample>[
        _sleep(DateTime(2026, 1, 1, 23)),
        _sleep(DateTime(2026, 1, 2, 23)),
        _sleep(DateTime(2026, 1, 3, 23)),
        _sleep(DateTime(2026, 1, 4, 23)),
      ]);
      expect(drift, closeTo(0, 1e-9));
    });
  });

  group('rollingBaseline', () {
    test('null when no samples of the requested signal exist', () {
      final b = rollingBaseline(
        <HealthSample>[_steps(DateTime(2026, 1, 1, 10), 5000)],
        30,
        signal: HealthSignalType.hrv,
      );
      expect(b, isNull);
    });

    test('null for a non-positive window', () {
      final b = rollingBaseline(
        <HealthSample>[_steps(DateTime(2026, 1, 1, 10), 5000)],
        0,
        signal: HealthSignalType.steps,
      );
      expect(b, isNull);
    });

    test('steps baseline sums per day, then mean + pop std-dev across days', () {
      // Day 1: 1000 + 1000 = 2000; Day 2: 4000.
      // mean 3000, pop std-dev = sqrt(((1000^2)+(1000^2))/2) = 1000.
      final b = rollingBaseline(
        <HealthSample>[
          _steps(DateTime(2026, 1, 1, 8), 1000),
          _steps(DateTime(2026, 1, 1, 20), 1000),
          _steps(DateTime(2026, 1, 2, 12), 4000),
        ],
        7,
        signal: HealthSignalType.steps,
      );
      expect(b, isNotNull);
      expect(b!.signal, HealthSignalType.steps);
      expect(b.mean, closeTo(3000, 1e-9));
      expect(b.standardDeviation, closeTo(1000, 1e-9));
      // sampleCount counts DAYS, not raw samples.
      expect(b.sampleCount, 2);
      expect(b.windowDays, 7);
      // computedAt defaults to the latest sample timestamp (deterministic).
      expect(b.computedAt, DateTime(2026, 1, 2, 12));
    });

    test('hrv baseline averages within day, then across days', () {
      // Day 1: mean(50, 60) = 55; Day 2: 65. baseline mean = 60.
      // pop std-dev = sqrt(((55-60)^2 + (65-60)^2)/2) = 5.
      final b = rollingBaseline(
        <HealthSample>[
          _hrv(DateTime(2026, 1, 1, 2), 50),
          _hrv(DateTime(2026, 1, 1, 4), 60),
          _hrv(DateTime(2026, 1, 2, 3), 65),
        ],
        14,
        signal: HealthSignalType.hrv,
      );
      expect(b!.mean, closeTo(60, 1e-9));
      expect(b.standardDeviation, closeTo(5, 1e-9));
      expect(b.sampleCount, 2);
    });

    test('single sample yields a baseline with zero spread', () {
      final b = rollingBaseline(
        <HealthSample>[_hrv(DateTime(2026, 1, 1, 3), 42)],
        30,
        signal: HealthSignalType.hrv,
      );
      expect(b!.mean, closeTo(42, 1e-9));
      expect(b.standardDeviation, closeTo(0, 1e-9));
      expect(b.sampleCount, 1);
      // zScore guards against division by zero spread.
      expect(b.zScore(99), 0);
    });

    test('window excludes days outside [asOf - (windowDays-1) .. asOf]', () {
      // asOf = Jan 10, windowDays = 2 -> include Jan 9 and Jan 10 only.
      final b = rollingBaseline(
        <HealthSample>[
          _steps(DateTime(2026, 1, 1, 10), 99999), // out of window, ignored
          _steps(DateTime(2026, 1, 9, 10), 2000),
          _steps(DateTime(2026, 1, 10, 10), 4000),
        ],
        2,
        signal: HealthSignalType.steps,
        asOf: DateTime(2026, 1, 10, 23, 59),
      );
      expect(b!.sampleCount, 2);
      expect(b.mean, closeTo(3000, 1e-9));
      // computedAt echoes the provided asOf.
      expect(b.computedAt, DateTime(2026, 1, 10, 23, 59));
    });

    test('sleepDuration baseline is over anchored onset timing', () {
      // Onsets 23:00 (1380) and 01:00 (anchored 1500) -> mean 1440, sd 60.
      final b = rollingBaseline(
        <HealthSample>[
          _sleep(DateTime(2026, 1, 1, 23)),
          _sleep(DateTime(2026, 1, 2, 1)),
        ],
        30,
        signal: HealthSignalType.sleepDuration,
      );
      expect(b!.mean, closeTo(1440, 1e-9));
      expect(b.standardDeviation, closeTo(60, 1e-9));
    });
  });

  group('trendDelta', () {
    test('null when baseline is null', () {
      expect(trendDelta(null, 100), isNull);
    });

    test('expresses recent value against baseline mean', () {
      final baseline = Baseline(
        signal: HealthSignalType.steps,
        mean: 3000,
        standardDeviation: 1000,
        sampleCount: 7,
        windowDays: 7,
        computedAt: DateTime(2026, 1, 7),
      );
      final td = trendDelta(baseline, 4500);
      expect(td, isNotNull);
      expect(td!.signal, HealthSignalType.steps);
      expect(td.previousValue, 3000);
      expect(td.currentValue, 4500);
      expect(td.delta, closeTo(1500, 1e-9));
      expect(td.percentChange, closeTo(50, 1e-9));
      expect(td.direction, TrendDirection.rising);
      // from/to default to the baseline's computedAt.
      expect(td.from, DateTime(2026, 1, 7));
      expect(td.to, DateTime(2026, 1, 7));
    });

    test('falling and steady directions', () {
      final baseline = Baseline(
        signal: HealthSignalType.hrv,
        mean: 60,
        standardDeviation: 5,
        sampleCount: 14,
        windowDays: 14,
        computedAt: DateTime(2026, 1, 14),
      );
      expect(trendDelta(baseline, 50)!.direction, TrendDirection.falling);
      expect(trendDelta(baseline, 60)!.direction, TrendDirection.steady);
    });

    test('percentChange is null when baseline mean is zero', () {
      final baseline = Baseline(
        signal: HealthSignalType.steps,
        mean: 0,
        standardDeviation: 0,
        sampleCount: 1,
        windowDays: 7,
        computedAt: DateTime(2026, 1, 1),
      );
      final td = trendDelta(baseline, 100);
      expect(td!.percentChange, isNull);
      expect(td.delta, closeTo(100, 1e-9));
    });

    test('honors explicit from/to window', () {
      final baseline = Baseline(
        signal: HealthSignalType.mood,
        mean: 3,
        standardDeviation: 1,
        sampleCount: 5,
        windowDays: 5,
        computedAt: DateTime(2026, 1, 5),
      );
      final td = trendDelta(
        baseline,
        4,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 1, 8),
      );
      expect(td!.from, DateTime(2026, 1, 1));
      expect(td.to, DateTime(2026, 1, 8));
    });
  });

  group('trendDeltaBetween', () {
    test('null when either baseline is null', () {
      final b = Baseline(
        signal: HealthSignalType.steps,
        mean: 3000,
        standardDeviation: 0,
        sampleCount: 1,
        windowDays: 30,
        computedAt: DateTime(2026, 1, 30),
      );
      expect(trendDeltaBetween(null, b), isNull);
      expect(trendDeltaBetween(b, null), isNull);
    });

    test('null when the two baselines describe different signals', () {
      final a = Baseline(
        signal: HealthSignalType.steps,
        mean: 3000,
        standardDeviation: 0,
        sampleCount: 1,
        windowDays: 30,
        computedAt: DateTime(2026, 1, 30),
      );
      final b = Baseline(
        signal: HealthSignalType.hrv,
        mean: 60,
        standardDeviation: 0,
        sampleCount: 1,
        windowDays: 7,
        computedAt: DateTime(2026, 1, 30),
      );
      expect(trendDeltaBetween(a, b), isNull);
    });

    test('compares recent baseline mean against the longer baseline mean', () {
      // 30-day norm 3000 vs recent 7-day 4500 -> delta +1500 (rising).
      final long = Baseline(
        signal: HealthSignalType.steps,
        mean: 3000,
        standardDeviation: 800,
        sampleCount: 30,
        windowDays: 30,
        computedAt: DateTime(2026, 1, 30),
      );
      final recent = Baseline(
        signal: HealthSignalType.steps,
        mean: 4500,
        standardDeviation: 500,
        sampleCount: 7,
        windowDays: 7,
        computedAt: DateTime(2026, 2, 6),
      );
      final td = trendDeltaBetween(long, recent);
      expect(td!.delta, closeTo(1500, 1e-9));
      expect(td.direction, TrendDirection.rising);
      expect(td.from, DateTime(2026, 1, 30));
      expect(td.to, DateTime(2026, 2, 6));
    });
  });
}
