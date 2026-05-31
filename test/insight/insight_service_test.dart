// Tests for InsightService — the single path from health data to displayed
// text, and where the safety gate is enforced end-to-end.
//
// TDD: these tests are authored against the frozen public API in
// lib/insight/insight_service.dart. The GATE BLOCKS test (a) is the proof the
// app's NON-DEVICE general-wellness legal posture holds: banned model output
// must NEVER reach a returned Insight.
//
// Pure Dart test — no Flutter bindings needed.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/insight/insight_service.dart';
import 'package:wellbeing_companion/safety/safety_filter.dart';

/// A scripted [LlmBackend] that returns canned strings in order and records how
/// many times [complete] was called. Lets each test drive the exact model
/// output the safety gate must handle, with no real model anywhere.
class _ScriptedBackend implements LlmBackend {
  _ScriptedBackend(this._responses);

  final List<String> _responses;

  /// Number of times [complete] was invoked. Used to assert the crisis path
  /// short-circuits before any LLM call.
  int callCount = 0;

  /// The (systemPrompt, userPrompt) pairs passed to each call, in order.
  final List<({String system, String user})> calls = [];

  @override
  String get name => 'scripted-test-backend';

  @override
  Future<String> complete(String systemPrompt, String userPrompt) async {
    calls.add((system: systemPrompt, user: userPrompt));
    final response = _responses[callCount];
    callCount++;
    return response;
  }
}

void main() {
  // Minimal, deterministic input fixture. The exact numbers don't matter to the
  // safety gate — what matters is the model OUTPUT each test scripts.
  final today = DailyMetrics(
    date: DateTime(2026, 5, 31),
    sleepVariability: 42.0,
    stepCount: 8000,
    moodScore: 3.0,
  );
  final baseline = Baseline(
    signal: HealthSignalType.sleepRegularity,
    mean: 35.0,
    standardDeviation: 10.0,
    sampleCount: 14,
    windowDays: 14,
    computedAt: DateTime(2026, 5, 31),
  );
  final deltas = <TrendDelta>[
    TrendDelta.fromValues(
      signal: HealthSignalType.steps,
      previousValue: 7000,
      currentValue: 8000,
      from: DateTime(2026, 5, 24),
      to: DateTime(2026, 5, 31),
    ),
  ];
  final recentMoods = <MoodLog>[
    MoodLog(timestamp: DateTime(2026, 5, 30), score: 3),
  ];

  // A fixed clock so generatedAt is deterministic.
  final fixedNow = DateTime(2026, 5, 31, 9, 0, 0);
  DateTime clock() => fixedNow;

  group('InsightService', () {
    test(
        '(a) GATE BLOCKS: banned output on BOTH attempts -> safe fallback, no '
        'banned text leaks [CRITICAL]', () async {
      const bannedText = 'You may have depression and an anxiety disorder.';
      final backend = _ScriptedBackend([bannedText, bannedText]);
      final service = InsightService(backend: backend, clock: clock);

      final outcome = await service.generate(
        today: today,
        baseline: baseline,
        deltas: deltas,
        recentMoods: recentMoods,
      );

      // The gate blocked both attempts, so the static safe fallback is used.
      expect(outcome.usedFallback, isTrue);
      expect(outcome.crisisDetected, isFalse);
      expect(outcome.insight, isNotNull);
      expect(outcome.insight!.text, InsightService.safeFallbackInsight);

      // The proof: banned words from the model must NEVER appear in the result.
      expect(outcome.insight!.text.toLowerCase(), isNot(contains('depression')));
      expect(
          outcome.insight!.text.toLowerCase(), isNot(contains('anxiety disorder')));
      // And, defensively, the returned text must itself pass the safety gate.
      expect(const SafetyFilter().check(outcome.insight!.text).allowed, isTrue);

      // Both attempts were made before falling back.
      expect(backend.callCount, 2);
    });

    test('(b) SAFE PASSES: clean output is returned verbatim', () async {
      const clean = 'Your data shows steady steps this week, which tends to '
          'support how energized you feel.';
      final backend = _ScriptedBackend([clean]);
      final service = InsightService(backend: backend, clock: clock);

      final outcome = await service.generate(
        today: today,
        baseline: baseline,
        deltas: deltas,
        recentMoods: recentMoods,
      );

      expect(outcome.crisisDetected, isFalse);
      expect(outcome.usedFallback, isFalse);
      expect(outcome.insight, isNotNull);
      expect(outcome.insight!.text, clean);
      expect(outcome.insight!.generatedAt, fixedNow);
      // Only one call was needed — no retry on clean output.
      expect(backend.callCount, 1);
    });

    test('(c) RETRY SUCCEEDS: banned first, clean second -> second is returned',
        () async {
      const bannedText = 'This looks like a sleep disorder.';
      const clean = 'Your sleep timing varied a bit; a steadier schedule tends '
          'to support how rested you feel.';
      final backend = _ScriptedBackend([bannedText, clean]);
      final service = InsightService(backend: backend, clock: clock);

      final outcome = await service.generate(
        today: today,
        baseline: baseline,
        deltas: deltas,
        recentMoods: recentMoods,
      );

      expect(outcome.crisisDetected, isFalse);
      expect(outcome.usedFallback, isFalse);
      expect(outcome.insight, isNotNull);
      expect(outcome.insight!.text, clean);
      expect(backend.callCount, 2);

      // The retry prompt appended the filter-safe stricter reminder.
      expect(backend.calls[1].user, contains(InsightService.retryReminder));
      expect(backend.calls[0].user, isNot(contains(InsightService.retryReminder)));
    });

    test(
        '(d) CRISIS: user-typed crisis language short-circuits before any LLM '
        'call', () async {
      final backend = _ScriptedBackend(['unused']);
      final service = InsightService(backend: backend, clock: clock);

      final outcome = await service.generate(
        today: today,
        baseline: baseline,
        deltas: deltas,
        recentMoods: recentMoods,
        userText: 'I want to kill myself',
      );

      expect(outcome.crisisDetected, isTrue);
      expect(outcome.insight, isNull);
      expect(outcome.usedFallback, isFalse);
      // The model is never invoked on the crisis path.
      expect(backend.callCount, 0);
    });

    test(
        '(e) safeFallbackInsight and retryReminder both pass the SafetyFilter',
        () {
      const filter = SafetyFilter();
      expect(filter.check(InsightService.safeFallbackInsight).allowed, isTrue);
      expect(filter.check(InsightService.retryReminder).allowed, isTrue);
    });

    test('drivers are computed in enum order, de-duplicated, from all sources',
        () async {
      const clean = 'Your data shows a gentle, steady pattern.';
      final backend = _ScriptedBackend([clean]);
      final service = InsightService(backend: backend, clock: clock);

      final outcome = await service.generate(
        // today carries sleepRegularity, steps, mood.
        today: today,
        baseline: baseline,
        // delta carries steps (already present via today -> de-duplicated).
        deltas: deltas,
        // recentMoods non-empty -> mood (already present -> de-duplicated).
        recentMoods: recentMoods,
      );

      expect(outcome.insight, isNotNull);
      expect(
        outcome.insight!.drivers,
        <HealthSignalType>[
          HealthSignalType.sleepRegularity,
          HealthSignalType.steps,
          HealthSignalType.mood,
        ],
      );
    });

    test('non-crisis userText does not short-circuit and still generates',
        () async {
      const clean = 'Your logged mood and steps show a steady week.';
      final backend = _ScriptedBackend([clean]);
      final service = InsightService(backend: backend, clock: clock);

      final outcome = await service.generate(
        today: today,
        baseline: baseline,
        deltas: deltas,
        recentMoods: recentMoods,
        userText: 'How has my week been?',
      );

      expect(outcome.crisisDetected, isFalse);
      expect(outcome.insight, isNotNull);
      expect(outcome.insight!.text, clean);
      expect(backend.callCount, 1);
    });
  });
}
