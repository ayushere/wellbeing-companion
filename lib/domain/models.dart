// Shared domain models for the wellbeing companion.
//
// Pure Dart, null-safe, NO Flutter imports. This is the platform-agnostic core
// that every other module (ingestion, derived-metrics engine, context builder,
// safety layer, UI) depends on.
//
// Design notes (see MVP-SPEC.md §4 and Appendix A):
//  * The derived-metrics engine is deterministic and local. These models carry
//    already-computed numbers; the LLM only ever *reflects on* them.
//  * `Insight.drivers` is load-bearing for the 2026 CDS transparency posture:
//    every insight must surface which of the user's own signals produced it.
//  * Nothing here characterizes data as abnormal/pathological/diagnostic. These
//    are neutral containers; clinical framing is forbidden by the safety layer.

/// The health signals this app reads and reflects on.
///
/// Tiers (MVP-SPEC.md §2) dictate phrasing confidence, not type membership:
///  * Tier 1 (ship first): [sleepRegularity], [circadianTiming], [steps].
///  * Tier 2 (cautious):   [hrv], [restingHeartRate].
///  * Self-logged:          [mood].
/// [sleepDuration] is a supporting raw signal for the Tier-1 sleep metrics.
enum HealthSignalType {
  sleepDuration,
  sleepRegularity,
  circadianTiming,
  steps,
  hrv,
  restingHeartRate,
  mood,
}

/// A single raw reading sourced from HealthKit / Health Connect (or a mood log).
///
/// [value] is intentionally a [double] for a uniform raw container across
/// signals (e.g. steps come through as a whole number, HRV in ms, mood as a
/// discrete score cast to double). Interpretation belongs to the metrics engine.
class HealthSample {
  const HealthSample({
    required this.type,
    required this.value,
    required this.timestamp,
  });

  final HealthSignalType type;
  final double value;
  final DateTime timestamp;

  HealthSample copyWith({
    HealthSignalType? type,
    double? value,
    DateTime? timestamp,
  }) {
    return HealthSample(
      type: type ?? this.type,
      value: value ?? this.value,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HealthSample &&
          other.type == type &&
          other.value == value &&
          other.timestamp == timestamp;

  @override
  int get hashCode => Object.hash(type, value, timestamp);

  @override
  String toString() =>
      'HealthSample(type: $type, value: $value, timestamp: $timestamp)';
}

/// Deterministic, locally-computed metrics for a single calendar day.
///
/// All metric fields are nullable: a given day may lack a given signal. [date]
/// should be a date-only marker (midnight local) identifying the day. None of
/// these fields imply a clinical threshold — they are the user's own numbers.
class DailyMetrics {
  const DailyMetrics({
    required this.date,
    this.sleepVariability,
    this.circadianDriftMinutes,
    this.stepCount,
    this.hrvMs,
    this.restingHr,
    this.moodScore,
  });

  /// The day this metrics row describes (date-only, local midnight).
  final DateTime date;

  /// Day-to-day variability in sleep (e.g. stddev of sleep timing/duration),
  /// in minutes. Higher = less consistent. Tier-1 signal.
  final double? sleepVariability;

  /// Signed drift of circadian timing (sleep onset/offset) vs the user's
  /// recent norm, in minutes. Positive = later. Tier-1 signal.
  final double? circadianDriftMinutes;

  /// Total steps for the day. Tier-1 signal.
  final int? stepCount;

  /// Mean heart-rate variability for the day, in milliseconds. Tier-2 signal.
  final double? hrvMs;

  /// Resting heart rate for the day, in beats per minute. Tier-2 signal.
  final double? restingHr;

  /// Aggregate self-logged mood for the day (mean of [MoodLog.score] values).
  /// Plain wellbeing descriptor only — never a proxy diagnosis.
  final double? moodScore;

  /// True when at least one metric is present for the day.
  bool get hasAnyMetric =>
      sleepVariability != null ||
      circadianDriftMinutes != null ||
      stepCount != null ||
      hrvMs != null ||
      restingHr != null ||
      moodScore != null;

  DailyMetrics copyWith({
    DateTime? date,
    double? sleepVariability,
    double? circadianDriftMinutes,
    int? stepCount,
    double? hrvMs,
    double? restingHr,
    double? moodScore,
  }) {
    return DailyMetrics(
      date: date ?? this.date,
      sleepVariability: sleepVariability ?? this.sleepVariability,
      circadianDriftMinutes:
          circadianDriftMinutes ?? this.circadianDriftMinutes,
      stepCount: stepCount ?? this.stepCount,
      hrvMs: hrvMs ?? this.hrvMs,
      restingHr: restingHr ?? this.restingHr,
      moodScore: moodScore ?? this.moodScore,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DailyMetrics &&
          other.date == date &&
          other.sleepVariability == sleepVariability &&
          other.circadianDriftMinutes == circadianDriftMinutes &&
          other.stepCount == stepCount &&
          other.hrvMs == hrvMs &&
          other.restingHr == restingHr &&
          other.moodScore == moodScore;

  @override
  int get hashCode => Object.hash(
        date,
        sleepVariability,
        circadianDriftMinutes,
        stepCount,
        hrvMs,
        restingHr,
        moodScore,
      );

  @override
  String toString() => 'DailyMetrics(date: $date, '
      'sleepVariability: $sleepVariability, '
      'circadianDriftMinutes: $circadianDriftMinutes, '
      'stepCount: $stepCount, hrvMs: $hrvMs, '
      'restingHr: $restingHr, moodScore: $moodScore)';
}

/// A rolling statistical baseline for one signal over a recent window.
///
/// Built as a reasonable personalization design choice (MVP-SPEC.md §3) — NOT
/// marketed as proven to beat population norms (that claim was refuted). It is a
/// neutral descriptive statistic and must never be used to set a clinical
/// threshold or characterize data as abnormal.
class Baseline {
  const Baseline({
    required this.signal,
    required this.mean,
    required this.standardDeviation,
    required this.sampleCount,
    required this.windowDays,
    required this.computedAt,
  });

  final HealthSignalType signal;
  final double mean;
  final double standardDeviation;

  /// Number of observations that fed this baseline.
  final int sampleCount;

  /// Length of the rolling window, in days.
  final int windowDays;

  /// When this baseline was computed.
  final DateTime computedAt;

  /// Standardized distance of [value] from the [mean], in units of
  /// [standardDeviation]. Returns 0 when [standardDeviation] is 0 (no spread).
  ///
  /// Purely a descriptive statistic for the deterministic metrics engine. It is
  /// NOT a clinical z-score and must not be surfaced as a diagnostic threshold.
  double zScore(double value) {
    if (standardDeviation == 0 || standardDeviation.isNaN) return 0;
    return (value - mean) / standardDeviation;
  }

  Baseline copyWith({
    HealthSignalType? signal,
    double? mean,
    double? standardDeviation,
    int? sampleCount,
    int? windowDays,
    DateTime? computedAt,
  }) {
    return Baseline(
      signal: signal ?? this.signal,
      mean: mean ?? this.mean,
      standardDeviation: standardDeviation ?? this.standardDeviation,
      sampleCount: sampleCount ?? this.sampleCount,
      windowDays: windowDays ?? this.windowDays,
      computedAt: computedAt ?? this.computedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Baseline &&
          other.signal == signal &&
          other.mean == mean &&
          other.standardDeviation == standardDeviation &&
          other.sampleCount == sampleCount &&
          other.windowDays == windowDays &&
          other.computedAt == computedAt;

  @override
  int get hashCode => Object.hash(
        signal,
        mean,
        standardDeviation,
        sampleCount,
        windowDays,
        computedAt,
      );

  @override
  String toString() => 'Baseline(signal: $signal, mean: $mean, '
      'standardDeviation: $standardDeviation, sampleCount: $sampleCount, '
      'windowDays: $windowDays, computedAt: $computedAt)';
}

/// Direction of a [TrendDelta] over its window.
enum TrendDirection { rising, falling, steady }

/// The change in one signal between two points in time.
///
/// Neutral trend context only (MVP-SPEC.md notes FDA does NOT affirmatively
/// bless trend display — keep it non-diagnostic). [delta] is
/// `current - previous`.
class TrendDelta {
  const TrendDelta({
    required this.signal,
    required this.previousValue,
    required this.currentValue,
    required this.delta,
    this.percentChange,
    required this.from,
    required this.to,
  });

  /// Convenience constructor that computes [delta] and [percentChange] from the
  /// two values. [percentChange] is null when [previousValue] is 0.
  factory TrendDelta.fromValues({
    required HealthSignalType signal,
    required double previousValue,
    required double currentValue,
    required DateTime from,
    required DateTime to,
  }) {
    final computedDelta = currentValue - previousValue;
    final double? pct =
        previousValue == 0 ? null : (computedDelta / previousValue) * 100.0;
    return TrendDelta(
      signal: signal,
      previousValue: previousValue,
      currentValue: currentValue,
      delta: computedDelta,
      percentChange: pct,
      from: from,
      to: to,
    );
  }

  final HealthSignalType signal;
  final double previousValue;
  final double currentValue;

  /// `currentValue - previousValue`.
  final double delta;

  /// Percent change relative to [previousValue], or null when it was 0.
  final double? percentChange;

  /// Window start (inclusive).
  final DateTime from;

  /// Window end (inclusive).
  final DateTime to;

  /// Coarse direction of the change. [steady] when [delta] is exactly 0.
  TrendDirection get direction {
    if (delta > 0) return TrendDirection.rising;
    if (delta < 0) return TrendDirection.falling;
    return TrendDirection.steady;
  }

  /// Absolute magnitude of the change.
  double get magnitude => delta.abs();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrendDelta &&
          other.signal == signal &&
          other.previousValue == previousValue &&
          other.currentValue == currentValue &&
          other.delta == delta &&
          other.percentChange == percentChange &&
          other.from == from &&
          other.to == to;

  @override
  int get hashCode => Object.hash(
        signal,
        previousValue,
        currentValue,
        delta,
        percentChange,
        from,
        to,
      );

  @override
  String toString() => 'TrendDelta(signal: $signal, '
      'previousValue: $previousValue, currentValue: $currentValue, '
      'delta: $delta, percentChange: $percentChange, '
      'from: $from, to: $to)';
}

/// A user-entered mood entry. Self-logged is the only mood source — the app
/// never infers mood from physiological signals.
///
/// [score] is a discrete self-report on a documented scale. By convention the
/// MVP uses 1..5 (1 = feeling very low, 5 = feeling very good), but the model
/// itself stores whatever integer the UI supplies; range is enforced upstream.
class MoodLog {
  const MoodLog({
    required this.timestamp,
    required this.score,
    this.note,
  });

  final DateTime timestamp;

  /// Discrete self-reported mood score (see class doc for the scale).
  final int score;

  /// Optional free-text note from the user.
  final String? note;

  MoodLog copyWith({
    DateTime? timestamp,
    int? score,
    String? note,
  }) {
    return MoodLog(
      timestamp: timestamp ?? this.timestamp,
      score: score ?? this.score,
      note: note ?? this.note,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MoodLog &&
          other.timestamp == timestamp &&
          other.score == score &&
          other.note == note;

  @override
  int get hashCode => Object.hash(timestamp, score, note);

  @override
  String toString() =>
      'MoodLog(timestamp: $timestamp, score: $score, note: $note)';
}

/// The reflective output surfaced to the user.
///
/// [text] is the plain-language reflection (must have passed the safety
/// post-filter before display). [drivers] lists which of the user's own signals
/// produced the insight — REQUIRED for the 2026 CDS transparency posture
/// (MVP-SPEC.md Appendix A "Transparency"): every insight is a reviewable
/// reflection, never an opaque verdict.
class Insight {
  const Insight({
    required this.text,
    required this.drivers,
    required this.generatedAt,
  });

  /// Plain-language, wellness-framed reflection text.
  final String text;

  /// The user's own signals that drove this insight (transparency contract).
  final List<HealthSignalType> drivers;

  /// When this insight was generated.
  final DateTime generatedAt;

  Insight copyWith({
    String? text,
    List<HealthSignalType>? drivers,
    DateTime? generatedAt,
  }) {
    return Insight(
      text: text ?? this.text,
      drivers: drivers ?? this.drivers,
      generatedAt: generatedAt ?? this.generatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Insight &&
          other.text == text &&
          _listEquals(other.drivers, drivers) &&
          other.generatedAt == generatedAt;

  @override
  int get hashCode => Object.hash(text, Object.hashAll(drivers), generatedAt);

  @override
  String toString() => 'Insight(text: $text, drivers: $drivers, '
      'generatedAt: $generatedAt)';
}

/// Order-sensitive value equality for two lists.
bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
