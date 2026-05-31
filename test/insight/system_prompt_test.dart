// Tests for the wellness system prompt + the context builder.
//
// Two FDA-non-device properties are load-bearing (MVP-SPEC.md Appendix A) and
// asserted here:
//   1. The system prompt actually carries the guardrail instructions (wellness
//      framing, transparency, generic "see a professional" allowance, static
//      988 rules) AND contains none of the banned stems itself — the prompt can
//      be logged/surfaced, so it must be as clean as the output it governs.
//   2. The context builder is deterministic for fixed input and emits none of
//      the banned stems in its scaffolding.

import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/insight/context_builder.dart';
import 'package:wellbeing_companion/insight/system_prompt.dart';

/// The avoid-list from MVP-SPEC.md Appendix A, as case-insensitive STEMS.
/// Stem matching is intentional: "treat" catches "treatment"/"treats",
/// "diagnos" catches "diagnose"/"diagnosis"/"diagnostic", "screen" catches
/// "screening", etc. These must never appear in user-facing output OR in the
/// prompt scaffolding the app sends and may log.
const List<String> bannedStems = <String>[
  'depress', // depression
  'anxiety disorder',
  'insomnia',
  'disorder',
  'clinical',
  'diagnos', // diagnose / diagnosis / diagnostic
  'patholog', // pathological / pathology
  'abnormal',
  'symptom',
  'screen', // screen / screening
  'treat', // treat / treatment
];

/// Returns every banned stem found (case-insensitive substring) in [text].
List<String> bannedStemsIn(String text) {
  final lower = text.toLowerCase();
  return bannedStems.where(lower.contains).toList();
}

/// Fully-populated, fixed metrics for the most recent day.
DailyMetrics fixedToday() => DailyMetrics(
      date: DateTime(2026, 5, 31),
      sleepVariability: 42.5,
      circadianDriftMinutes: 35.0,
      stepCount: 6234,
      hrvMs: 58.3,
      restingHr: 61.0,
      moodScore: 2.5,
    );

/// A fixed rolling baseline for one signal.
Baseline fixedBaseline() => Baseline(
      signal: HealthSignalType.sleepRegularity,
      mean: 30.0,
      standardDeviation: 8.0,
      sampleCount: 14,
      windowDays: 14,
      computedAt: DateTime(2026, 5, 31, 6),
    );

/// Fixed list of trend deltas across several signals (mix of directions and a
/// zero-previous case so percentChange-null path is exercised).
List<TrendDelta> fixedDeltas() => <TrendDelta>[
      TrendDelta.fromValues(
        signal: HealthSignalType.steps,
        previousValue: 8000,
        currentValue: 6234,
        from: DateTime(2026, 5, 24),
        to: DateTime(2026, 5, 31),
      ),
      TrendDelta.fromValues(
        signal: HealthSignalType.sleepRegularity,
        previousValue: 30,
        currentValue: 42.5,
        from: DateTime(2026, 5, 24),
        to: DateTime(2026, 5, 31),
      ),
      TrendDelta.fromValues(
        signal: HealthSignalType.hrv,
        previousValue: 0,
        currentValue: 58.3,
        from: DateTime(2026, 5, 24),
        to: DateTime(2026, 5, 31),
      ),
    ];

/// Fixed self-logged mood entries (one with a plain note, one without).
List<MoodLog> fixedMoods() => <MoodLog>[
      MoodLog(
        timestamp: DateTime(2026, 5, 30, 21),
        score: 2,
        note: 'felt low and tired',
      ),
      MoodLog(timestamp: DateTime(2026, 5, 31, 8), score: 3),
    ];

void main() {
  group('wellnessSystemPrompt — guardrail instructions present', () {
    test('frames itself as general wellness, not therapy / not a device', () {
      expect(wellnessSystemPrompt, contains('general wellness'));
      expect(wellnessSystemPrompt, contains('not a medical device'));
      expect(wellnessSystemPrompt, contains('NOT a therapist'));
    });

    test('forbids naming or implying any disease/condition', () {
      expect(wellnessSystemPrompt, contains('NEVER name or imply any disease'));
    });

    test('requires transparency about which of the user\'s signals drove it',
        () {
      expect(
        wellnessSystemPrompt.toLowerCase(),
        contains("which of the user's own signals"),
      );
    });

    test('includes the generic see-a-professional allowance', () {
      expect(
        wellnessSystemPrompt,
        contains('check in with a healthcare professional'),
      );
    });

    test('carries the static 988 crisis-line rules', () {
      expect(wellnessSystemPrompt, contains('988 Suicide & Crisis Lifeline'));
      expect(wellnessSystemPrompt, contains('calling or texting 988'));
      // Crisis routing must be framed as static info on user-typed language,
      // never inferred from the signals.
      expect(wellnessSystemPrompt, contains('static safety information'));
      expect(wellnessSystemPrompt.toLowerCase(),
          contains('never infer from the numbers'));
    });
  });

  group('wellnessSystemPrompt — contains no banned stems itself', () {
    test('the prompt string is free of every banned stem', () {
      expect(
        bannedStemsIn(wellnessSystemPrompt),
        isEmpty,
        reason: 'system prompt must not contain banned stems; it can be logged '
            'or surfaced and must be as clean as the output it governs',
      );
    });
  });

  group('buildUserPrompt — determinism', () {
    test('identical (but separately constructed) input yields identical output',
        () {
      final a = buildUserPrompt(
        fixedToday(),
        fixedBaseline(),
        fixedDeltas(),
        fixedMoods(),
      );
      final b = buildUserPrompt(
        fixedToday(),
        fixedBaseline(),
        fixedDeltas(),
        fixedMoods(),
      );
      expect(a, equals(b));
    });

    test('repeated calls on the same instances are byte-identical', () {
      final today = fixedToday();
      final baseline = fixedBaseline();
      final deltas = fixedDeltas();
      final moods = fixedMoods();
      final first = buildUserPrompt(today, baseline, deltas, moods);
      final second = buildUserPrompt(today, baseline, deltas, moods);
      expect(first, equals(second));
    });
  });

  group('buildUserPrompt — contains no banned stems', () {
    test('fully-populated input produces no banned stems', () {
      final out = buildUserPrompt(
        fixedToday(),
        fixedBaseline(),
        fixedDeltas(),
        fixedMoods(),
      );
      expect(bannedStemsIn(out), isEmpty);
    });

    test('empty / missing-signal input also produces no banned stems', () {
      final out = buildUserPrompt(
        DailyMetrics(date: DateTime(2026, 5, 31)),
        fixedBaseline(),
        const <TrendDelta>[],
        const <MoodLog>[],
      );
      expect(bannedStemsIn(out), isEmpty);
    });
  });

  group('buildUserPrompt — neutral content & transparency', () {
    late String out;

    setUp(() {
      out = buildUserPrompt(
        fixedToday(),
        fixedBaseline(),
        fixedDeltas(),
        fixedMoods(),
      );
    });

    test('lists which signals are present (transparency scaffold)', () {
      expect(out, contains('Signals present today:'));
      expect(out, contains('steps'));
      expect(out, contains('logged mood'));
    });

    test('uses plain trend words, no interpretation', () {
      expect(out, contains('falling')); // steps 8000 -> 6234
      expect(out, contains('rising')); // sleep regularity 30 -> 42.5
    });

    test('surfaces the actual numbers it was given', () {
      expect(out, contains('6234')); // step count
      expect(out, contains('58.3')); // hrv
      expect(out, contains('2026-05-31')); // deterministic ISO date
    });

    test('reflects the missing-signal case honestly', () {
      final empty = buildUserPrompt(
        DailyMetrics(date: DateTime(2026, 5, 31)),
        fixedBaseline(),
        const <TrendDelta>[],
        const <MoodLog>[],
      );
      expect(empty, contains('No signals were recorded for today.'));
      expect(empty, contains('No recent trend data.'));
      expect(empty, contains('No mood entries logged recently.'));
    });
  });
}
