// Pins InsightService's behavior when the backend THROWS (as opposed to
// returning text the safety gate blocks).
//
// Contract (insight_service.dart §4): the single retry + static fallback path
// exists ONLY for SafetyGuard BLOCKS — i.e. the model returned text that didn't
// pass the filter. A thrown exception (transport/auth failure, or an on-device
// model that isn't installed) is NOT a block: it must propagate to the caller
// (per the LlmBackend contract, "surface an error rather than a partial or
// fabricated insight"), and there must be NO retry — complete() is called
// exactly once.
//
// Pure Dart test — no Flutter bindings needed.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/insight/insight_service.dart';
import 'package:wellbeing_companion/llm/openai_compatible_backend.dart';

/// A backend whose [complete] always throws the supplied error, recording how
/// many times it was invoked so the "no retry on a thrown error" rule can be
/// asserted.
class _ThrowingBackend implements LlmBackend {
  _ThrowingBackend(this._error);

  final Object _error;

  /// Number of times [complete] was invoked.
  int callCount = 0;

  @override
  String get name => 'throwing-test-backend';

  @override
  Future<String> complete(String systemPrompt, String userPrompt) async {
    callCount++;
    throw _error;
  }
}

void main() {
  // Minimal, deterministic fixture. The values are irrelevant here — what
  // matters is that the backend throws before any safety check runs.
  final today = DailyMetrics(
    date: DateTime(2026, 5, 31),
    stepCount: 8000,
    moodScore: 3.0,
  );
  final baseline = Baseline(
    signal: HealthSignalType.steps,
    mean: 7500.0,
    standardDeviation: 800.0,
    sampleCount: 14,
    windowDays: 14,
    computedAt: DateTime(2026, 5, 31),
  );
  const deltas = <TrendDelta>[];
  const recentMoods = <MoodLog>[];

  group('InsightService rethrows backend exceptions (no retry/fallback)', () {
    test(
        '(1) StateError from complete() propagates and complete is called '
        'exactly once', () async {
      // Mirrors the on-device "model not installed" path (OnDeviceBackend
      // throws StateError before any model run).
      final backend = _ThrowingBackend(
        StateError('On-device model not installed. Download it in Settings.'),
      );
      final service = InsightService(backend: backend);

      await expectLater(
        service.generate(
          today: today,
          baseline: baseline,
          deltas: deltas,
          recentMoods: recentMoods,
        ),
        throwsA(isA<StateError>()),
      );

      // No retry, no fallback: a thrown error is not a safety BLOCK.
      expect(backend.callCount, 1);
    });

    test(
        '(2) LlmBackendException from complete() propagates and complete is '
        'called exactly once', () async {
      // Mirrors an off-device transport/HTTP failure surfaced by the
      // OpenAI-compatible backends.
      final backend = _ThrowingBackend(
        const LlmBackendException('backend returned HTTP 500', statusCode: 500),
      );
      final service = InsightService(backend: backend);

      await expectLater(
        service.generate(
          today: today,
          baseline: baseline,
          deltas: deltas,
          recentMoods: recentMoods,
        ),
        throwsA(isA<LlmBackendException>()),
      );

      expect(backend.callCount, 1);
    });
  });
}
