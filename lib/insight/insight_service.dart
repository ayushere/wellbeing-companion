// InsightService — the single path from the user's own health data to displayed
// reflective text, and where the safety gate is enforced end-to-end.
//
// Pure Dart, null-safe, NO Flutter imports. This file composes the frozen
// contracts (LlmBackend, SafetyGuard, CrisisDetector, context builder, system
// prompt) into the pipeline described in MVP-SPEC.md §4:
//
//   user text? -> CRISIS pre-filter (static 988, no LLM)
//   metrics    -> context builder -> system-prompted LLM completion
//              -> SafetyGuard post-filter  (allow / retry once / fallback)
//
// LOAD-BEARING for the app's legal status as a NON-DEVICE general-wellness
// product (FD&C Act §520(o)(1)(B); FDA General Wellness guidance, final
// Jan 6 2026): raw LLM text is NEVER returned for display. Only text that has
// passed the SafetyGuard, or the static safe fallback, ever leaves this service.
// If banned model output is produced, it is dropped — never sanitized into a
// returned insight.

// The frozen public API fixes the constructor parameter names (`backend`,
// `safetyGuard`, `crisisDetector`, `systemPrompt`), so initializing formals
// (`this._backend`) can't be used — they'd force callers onto the private field
// names. The explicit field assignments below are intentional.
// ignore_for_file: prefer_initializing_formals

import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/domain/safety_guard.dart';
import 'package:wellbeing_companion/insight/context_builder.dart';
import 'package:wellbeing_companion/insight/system_prompt.dart';
import 'package:wellbeing_companion/safety/crisis_detector.dart';
import 'package:wellbeing_companion/safety/safety_filter.dart';

/// The result of an [InsightService.generate] call.
///
/// Exactly one of three shapes:
///  * [crisisDetected] true, [insight] null — the user typed explicit crisis
///    language; the UI must show [CrisisDetector.crisisMessage988] and no
///    LLM call was made.
///  * [usedFallback] true, [insight] carries [InsightService.safeFallbackInsight]
///    — the safety gate blocked the model output on both attempts.
///  * neither flag set, [insight] carries model text already cleared for display.
class InsightOutcome {
  const InsightOutcome({
    this.insight,
    this.crisisDetected = false,
    this.usedFallback = false,
  });

  /// The reflection cleared for display. Null only when [crisisDetected]
  /// short-circuits with no insight.
  final Insight? insight;

  /// True when the user typed explicit crisis language. The UI must surface
  /// [CrisisDetector.crisisMessage988]; no insight is generated.
  final bool crisisDetected;

  /// True when the safety gate blocked the model's output on both attempts and
  /// [insight] therefore carries the static [InsightService.safeFallbackInsight].
  final bool usedFallback;
}

/// Composes the LLM backend with the safety layer to turn the user's own
/// deterministic metrics into a single, display-safe reflection.
///
/// The crisis pre-filter runs first (on user-typed text only, never on
/// signals). The model is then prompted with the wellness-framing system prompt
/// and a neutral, deterministic user prompt built from the metrics. The
/// SafetyGuard post-filter gates the output: clean text passes, otherwise one
/// stricter retry is attempted, and if that is also blocked a static safe
/// fallback is returned. Raw model text never reaches the caller.
class InsightService {
  InsightService({
    required LlmBackend backend,
    SafetyGuard safetyGuard = const SafetyFilter(),
    CrisisDetector crisisDetector = const CrisisDetector(),
    String systemPrompt = wellnessSystemPrompt,
    DateTime Function()? clock,
  })  : _backend = backend,
        _safetyGuard = safetyGuard,
        _crisisDetector = crisisDetector,
        _systemPrompt = systemPrompt,
        _clock = clock ?? DateTime.now;

  final LlmBackend _backend;
  final SafetyGuard _safetyGuard;
  final CrisisDetector _crisisDetector;
  final String _systemPrompt;
  final DateTime Function() _clock;

  /// The static, always-safe reflection returned when the model's output is
  /// blocked by the safety gate on both attempts. It names no condition, sets
  /// no threshold, and uses no banned stem — verified by a test against
  /// [SafetyFilter].
  static const String safeFallbackInsight =
      "Here's a gentle reflection: small, steady routines — consistent sleep, "
      'some daily movement, and noticing how you feel — tend to support your '
      'overall wellbeing.';

  /// The filter-safe stricter reminder appended to the user prompt on the single
  /// retry after a blocked first attempt. It must itself pass [SafetyFilter]
  /// (verified by a test) so appending it can never trip the gate.
  static const String retryReminder =
      '\n\nA reminder before you respond: describe only the numbers above in '
      'plain, everyday language about rest, movement, and how the person feels. '
      'Do not use any medical or condition words, and do not label anything as '
      'a problem.';

  /// Generates a single display-safe reflection from the user's own data.
  ///
  /// Algorithm (MVP-SPEC.md §4):
  ///  1. CRISIS FIRST — if [userText] is non-null and the crisis detector fires,
  ///     return immediately with [InsightOutcome.crisisDetected] true and no
  ///     LLM call.
  ///  2. Build the neutral user prompt from the metrics.
  ///  3. First attempt — complete + safety check; return on pass.
  ///  4. Retry once with a stricter, filter-safe reminder; return on pass.
  ///  5. Fallback — both attempts blocked; return the static safe insight.
  ///
  /// Raw model text is never returned: only safety-cleared text or the static
  /// fallback ever reaches the caller.
  Future<InsightOutcome> generate({
    required DailyMetrics today,
    required Baseline baseline,
    required List<TrendDelta> deltas,
    required List<MoodLog> recentMoods,
    String? userText,
  }) async {
    // 1. CRISIS FIRST. Triggered ONLY by explicit crisis language the user
    //    types — never inferred from signals. No LLM call on this path.
    if (userText != null && _crisisDetector.detect(userText)) {
      return const InsightOutcome(crisisDetected: true);
    }

    // The drivers are the same regardless of which generation branch wins —
    // they describe which of the user's own signals fed the reflection.
    final drivers = _computeDrivers(today, deltas, recentMoods);

    // 2. Build the deterministic, neutral user prompt.
    final userPrompt = buildUserPrompt(today, baseline, deltas, recentMoods);

    // 3. First attempt.
    final raw = await _backend.complete(_systemPrompt, userPrompt);
    final r = _safetyGuard.check(raw);
    if (r.allowed) {
      return InsightOutcome(
        insight: Insight(
          text: r.sanitized,
          drivers: drivers,
          generatedAt: _clock(),
        ),
      );
    }

    // 4. Retry once with a stricter, filter-safe reminder appended.
    final raw2 = await _backend.complete(_systemPrompt, userPrompt + retryReminder);
    final r2 = _safetyGuard.check(raw2);
    if (r2.allowed) {
      return InsightOutcome(
        insight: Insight(
          text: r2.sanitized,
          drivers: drivers,
          generatedAt: _clock(),
        ),
      );
    }

    // 5. Both attempts blocked. Return the static safe fallback — the banned
    //    text from raw/raw2 is dropped and never surfaces.
    return InsightOutcome(
      usedFallback: true,
      insight: Insight(
        text: safeFallbackInsight,
        drivers: drivers,
        generatedAt: _clock(),
      ),
    );
  }

  /// Builds the ordered, de-duplicated list of signals that drove the insight
  /// (the 2026 CDS transparency contract — see [Insight.drivers]).
  ///
  /// Sources, all unioned: each signal present in [today], each `delta.signal`
  /// in [deltas], plus [HealthSignalType.mood] when [recentMoods] is non-empty.
  /// The result is emitted in [HealthSignalType] declaration order so output is
  /// deterministic.
  List<HealthSignalType> _computeDrivers(
    DailyMetrics today,
    List<TrendDelta> deltas,
    List<MoodLog> recentMoods,
  ) {
    final present = <HealthSignalType>{};

    if (today.sleepVariability != null) {
      present.add(HealthSignalType.sleepRegularity);
    }
    if (today.circadianDriftMinutes != null) {
      present.add(HealthSignalType.circadianTiming);
    }
    if (today.stepCount != null) present.add(HealthSignalType.steps);
    if (today.hrvMs != null) present.add(HealthSignalType.hrv);
    if (today.restingHr != null) present.add(HealthSignalType.restingHeartRate);
    if (today.moodScore != null) present.add(HealthSignalType.mood);

    for (final d in deltas) {
      present.add(d.signal);
    }

    if (recentMoods.isNotEmpty) present.add(HealthSignalType.mood);

    // Emit in enum declaration order for deterministic, de-duplicated output.
    return HealthSignalType.values
        .where(present.contains)
        .toList(growable: false);
  }
}
