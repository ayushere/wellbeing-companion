// Deterministic derived-metrics engine for the wellbeing companion.
//
// Pure Dart, null-safe, NO Flutter imports, NO I/O. This is the deterministic,
// local layer of MVP-SPEC.md §4: it consumes raw [HealthSample]s and produces
// already-computed numbers ([DailyMetrics], [Baseline], [TrendDelta]). The LLM
// only ever *reflects on* these numbers — it never computes health math itself.
//
// Design principles:
//  * Deterministic & reproducible. No clocks, no randomness, no I/O. Anything
//    time-dependent (e.g. a baseline's `computedAt`) is derived from the data or
//    passed in by the caller, so the open-source eval suite (MVP-SPEC.md §7) can
//    pin known-input/known-output behavior.
//  * Graceful on empty/sparse data. Every scalar function returns `null` rather
//    than throwing; [computeDailyMetrics] returns `[]` for empty input. Callers
//    never have to guard against exceptions from this layer.
//  * Neutral statistics only. These are descriptive numbers about the user's own
//    data. Nothing here sets a clinical threshold or characterizes data as
//    abnormal/pathological — that framing is forbidden by the safety layer
//    (see lib/domain/safety_guard.dart and MVP-SPEC.md Appendix A).
//
// Sample-encoding conventions (the raw container is uniform; interpretation
// lives here, per HealthSample's doc):
//  * sleepDuration : `value` = sleep duration in MINUTES; `timestamp` = sleep
//    ONSET (the moment sleep began). The onset's local time-of-day is the
//    canonical sleep-onset signal used for regularity/drift.
//  * circadianTiming : `value` = sleep-onset clock time in MINUTES-AFTER-MIDNIGHT
//    (0..1439). Used as an onset source when sleepDuration is absent.
//  * steps : `value` = step count for that reading (summed per day).
//  * hrv : `value` = HRV in milliseconds (averaged per day).
//  * restingHeartRate : `value` = resting HR in bpm (averaged per day).
//  * mood : `value` = self-reported mood score (averaged per day).
//
// Sleep-onset anchoring: bedtimes straddle midnight (23:30 vs 00:30 are 23h
// apart on a naive clock but ~1h apart in reality). To keep timing statistics
// meaningful, onset minutes earlier than noon are anchored to the following
// "sleep day" by adding 1440. Evening onsets land in [720, 1439]; early-morning
// onsets land in [1440, 2159]. All onset-based math below operates on these
// anchored minutes.

import 'dart:math' as math;

import '../domain/models.dart';

/// One Dart day in minutes.
const int _minutesPerDay = 1440;

/// Noon, in minutes after midnight. The anchor boundary for sleep onset.
const int _noonMinutes = 720;

// ---------------------------------------------------------------------------
// Daily metrics
// ---------------------------------------------------------------------------

/// Groups [samples] by local calendar day and reduces each day to a
/// [DailyMetrics] row.
///
/// Per-day reductions:
///  * [DailyMetrics.stepCount]  — SUM of that day's `steps` samples.
///  * [DailyMetrics.hrvMs]      — MEAN of that day's `hrv` samples.
///  * [DailyMetrics.restingHr]  — MEAN of that day's `restingHeartRate` samples.
///  * [DailyMetrics.moodScore]  — MEAN of that day's `mood` samples.
///  * [DailyMetrics.sleepVariability] — population std-dev (in minutes) of the
///    anchored sleep-onset times *within that day* (only meaningful when a day
///    has 2+ sleep segments, e.g. a nap plus a night; otherwise `null`).
///    Cross-day regularity is the job of the window-level [sleepVariability].
///  * [DailyMetrics.circadianDriftMinutes] — signed minutes that the day's
///    sleep onset sits relative to the window's median onset (positive = later
///    than the user's recent norm). `null` when fewer than two distinct sleep
///    days are present (no norm to compare against).
///
/// Returns rows sorted by [DailyMetrics.date] ascending. Each `date` is the
/// local midnight marking the day. Returns `[]` for empty input. Never throws.
List<DailyMetrics> computeDailyMetrics(List<HealthSample> samples) {
  if (samples.isEmpty) return const <DailyMetrics>[];

  // Bucket every sample under its local date-only key.
  final Map<DateTime, List<HealthSample>> byDay = <DateTime, List<HealthSample>>{};
  for (final s in samples) {
    final day = _dateOnly(s.timestamp);
    (byDay[day] ??= <HealthSample>[]).add(s);
  }

  // Window-level median sleep onset, used to express each day's circadian
  // drift relative to the user's recent norm.
  final List<double> allOnsets = _onsetMinutes(samples);
  final double? windowMedianOnset =
      allOnsets.isEmpty ? null : _median(allOnsets);
  // Drift needs a norm built from more than a single night.
  final bool hasOnsetNorm = _distinctSleepDays(samples) >= 2;

  final List<DateTime> days = byDay.keys.toList()..sort();
  final List<DailyMetrics> result = <DailyMetrics>[];

  for (final day in days) {
    final List<HealthSample> dayly = byDay[day]!;

    // Steps: sum (rounded to a whole count).
    final List<double> steps = _values(dayly, HealthSignalType.steps);
    final int? stepCount =
        steps.isEmpty ? null : steps.reduce((a, b) => a + b).round();

    // HRV / RHR / mood: per-day means.
    final double? hrvMs = _meanOrNull(_values(dayly, HealthSignalType.hrv));
    final double? restingHr =
        _meanOrNull(_values(dayly, HealthSignalType.restingHeartRate));
    final double? moodScore =
        _meanOrNull(_values(dayly, HealthSignalType.mood));

    // Sleep onsets recorded on this day.
    final List<double> dayOnsets = _onsetMinutes(dayly);

    // Within-day onset spread (naps + night, etc.).
    final double? daySleepVariability =
        dayOnsets.length >= 2 ? _populationStdDev(dayOnsets) : null;

    // Day vs window-median onset.
    double? circadianDrift;
    if (hasOnsetNorm && windowMedianOnset != null && dayOnsets.isNotEmpty) {
      circadianDrift = _median(dayOnsets) - windowMedianOnset;
    }

    result.add(
      DailyMetrics(
        date: day,
        sleepVariability: daySleepVariability,
        circadianDriftMinutes: circadianDrift,
        stepCount: stepCount,
        hrvMs: hrvMs,
        restingHr: restingHr,
        moodScore: moodScore,
      ),
    );
  }

  return result;
}

// ---------------------------------------------------------------------------
// Sleep regularity (timing variability)
// ---------------------------------------------------------------------------

/// Population standard deviation of anchored sleep-onset times across [samples],
/// in minutes. Higher = less consistent bedtimes (a Tier-1 regularity signal).
///
/// Onset is sourced from `sleepDuration` timestamps and/or `circadianTiming`
/// values (see file header). Returns `null` when fewer than two onset
/// observations are available — variability is undefined for a single night.
/// Never throws.
double? sleepVariability(List<HealthSample> samples) {
  final List<double> onsets = _onsetMinutes(samples);
  if (onsets.length < 2) return null;
  return _populationStdDev(onsets);
}

// ---------------------------------------------------------------------------
// Circadian drift (shift in median onset over the window)
// ---------------------------------------------------------------------------

/// Signed shift in the user's median sleep-onset time across the window covered
/// by [samples], in minutes. Positive = onset drifted LATER; negative = earlier.
///
/// The window's distinct sleep days are split in half by date (earlier vs
/// later); the result is `medianOnset(laterHalf) - medianOnset(earlierHalf)`.
/// This is the "bedtime has drifted later over two weeks" reflection in
/// MVP-SPEC.md Appendix A — framed neutrally, never as a disorder.
///
/// Returns `null` when there are fewer than two distinct sleep days (no shift to
/// measure). When an odd number of days is present, the middle day is excluded
/// from both halves so the comparison is symmetric. Never throws.
double? circadianDriftMinutes(List<HealthSample> samples) {
  // Map each distinct sleep day to that day's median anchored onset.
  final Map<DateTime, List<double>> onsetsByDay = <DateTime, List<double>>{};
  for (final s in samples) {
    final double? onset = _onsetMinutesForSample(s);
    if (onset == null) continue;
    (onsetsByDay[_dateOnly(s.timestamp)] ??= <double>[]).add(onset);
  }
  if (onsetsByDay.length < 2) return null;

  final List<DateTime> days = onsetsByDay.keys.toList()..sort();
  final List<double> dailyOnset =
      days.map((d) => _median(onsetsByDay[d]!)).toList();

  final int n = dailyOnset.length;
  final int half = n ~/ 2;
  final List<double> earlier = dailyOnset.sublist(0, half);
  // For odd counts, skip the middle day so the two halves are equal length.
  final List<double> later = dailyOnset.sublist(n - half);

  return _median(later) - _median(earlier);
}

// ---------------------------------------------------------------------------
// Rolling baseline
// ---------------------------------------------------------------------------

/// Builds a rolling [Baseline] for [signal] over the most recent [windowDays]
/// days present in [samples].
///
/// Samples are first reduced to one value PER DAY (SUM for `steps`; anchored
/// onset MEDIAN for `sleepDuration`/`circadianTiming`; MEAN for every other
/// signal), then the baseline's [Baseline.mean] and [Baseline.standardDeviation]
/// (population) are computed across those daily values. Reducing per day first
/// keeps a chatty sampling day from dominating the statistic.
///
/// The window is the [windowDays] most recent distinct days ending at [asOf]
/// (date-only). When [asOf] is omitted it defaults to the latest sample's day,
/// keeping the function pure and deterministic. [Baseline.sampleCount] is the
/// number of days that fed the baseline; [Baseline.computedAt] echoes [asOf]
/// (or the latest sample timestamp) so callers don't need a clock.
///
/// This is a neutral descriptive statistic (MVP-SPEC.md §3) — never a clinical
/// threshold. Returns `null` when no samples of [signal] exist (or [windowDays]
/// is not positive). Never throws.
Baseline? rollingBaseline(
  List<HealthSample> samples,
  int windowDays, {
  required HealthSignalType signal,
  DateTime? asOf,
}) {
  if (windowDays <= 0) return null;

  final List<HealthSample> ofSignal =
      samples.where((s) => s.type == signal).toList();
  if (ofSignal.isEmpty) return null;

  // Anchor the window end.
  final DateTime latestTs = ofSignal
      .map((s) => s.timestamp)
      .reduce((a, b) => a.isAfter(b) ? a : b);
  final DateTime windowEndDay = _dateOnly(asOf ?? latestTs);
  // Inclusive window: [windowEndDay - (windowDays - 1) .. windowEndDay].
  final DateTime windowStartDay =
      windowEndDay.subtract(Duration(days: windowDays - 1));

  // Group in-window samples by day.
  final Map<DateTime, List<double>> byDay = <DateTime, List<double>>{};
  for (final s in ofSignal) {
    final DateTime day = _dateOnly(s.timestamp);
    if (day.isBefore(windowStartDay) || day.isAfter(windowEndDay)) continue;
    final double? v = _baselineValueForSample(s);
    if (v == null) continue;
    (byDay[day] ??= <double>[]).add(v);
  }
  if (byDay.isEmpty) return null;

  // Reduce each day to a single representative value.
  final List<double> dailyValues = <double>[];
  for (final entry in byDay.entries) {
    dailyValues.add(_reduceDay(signal, entry.value));
  }

  final double mean = _mean(dailyValues);
  final double sd = _populationStdDev(dailyValues);
  final DateTime computedAt = asOf ?? latestTs;

  return Baseline(
    signal: signal,
    mean: mean,
    standardDeviation: sd,
    sampleCount: dailyValues.length,
    windowDays: windowDays,
    computedAt: computedAt,
  );
}

// ---------------------------------------------------------------------------
// Trend delta (recent vs baseline)
// ---------------------------------------------------------------------------

/// Expresses a recent value against a [baseline] as a [TrendDelta].
///
/// `previousValue` is the baseline mean and `currentValue` is [recentValue], so
/// [TrendDelta.delta] is `recentValue - baseline.mean` (positive = above the
/// rolling norm) and [TrendDelta.direction] reads off naturally. This is neutral
/// trend context only — MVP-SPEC.md notes the FDA does NOT affirmatively bless
/// trend display, so keep it non-diagnostic.
///
/// [from]/[to] default to [Baseline.computedAt] when omitted (the function takes
/// no clock). The delta's `signal` is inherited from the baseline. Returns
/// `null` when [baseline] is `null`. Never throws.
TrendDelta? trendDelta(
  Baseline? baseline,
  double recentValue, {
  DateTime? from,
  DateTime? to,
}) {
  if (baseline == null) return null;
  return TrendDelta.fromValues(
    signal: baseline.signal,
    previousValue: baseline.mean,
    currentValue: recentValue,
    from: from ?? baseline.computedAt,
    to: to ?? baseline.computedAt,
  );
}

/// Compares a [recent] baseline against a longer-window [baseline] (e.g. a
/// 7-day mean vs a 30-day mean) as a [TrendDelta] on their means.
///
/// Convenience over [trendDelta] when "recent" is itself a rolling baseline.
/// `from` defaults to the longer baseline's `computedAt`, `to` to the recent
/// baseline's `computedAt`. Returns `null` when either baseline is `null` or the
/// two describe different signals. Never throws.
TrendDelta? trendDeltaBetween(Baseline? baseline, Baseline? recent) {
  if (baseline == null || recent == null) return null;
  if (baseline.signal != recent.signal) return null;
  return TrendDelta.fromValues(
    signal: baseline.signal,
    previousValue: baseline.mean,
    currentValue: recent.mean,
    from: baseline.computedAt,
    to: recent.computedAt,
  );
}

// ---------------------------------------------------------------------------
// Internal helpers (private; pure math)
// ---------------------------------------------------------------------------

/// Local date-only marker (midnight) for [ts].
DateTime _dateOnly(DateTime ts) => DateTime(ts.year, ts.month, ts.day);

/// Raw values of [type] within [samples], preserving order.
List<double> _values(List<HealthSample> samples, HealthSignalType type) =>
    samples.where((s) => s.type == type).map((s) => s.value).toList();

/// Number of distinct calendar days that carry a sleep-onset observation.
int _distinctSleepDays(List<HealthSample> samples) {
  final Set<DateTime> days = <DateTime>{};
  for (final s in samples) {
    if (_onsetMinutesForSample(s) != null) days.add(_dateOnly(s.timestamp));
  }
  return days.length;
}

/// All anchored sleep-onset minutes derivable from [samples].
List<double> _onsetMinutes(List<HealthSample> samples) {
  final List<double> out = <double>[];
  for (final s in samples) {
    final double? onset = _onsetMinutesForSample(s);
    if (onset != null) out.add(onset);
  }
  return out;
}

/// Anchored sleep-onset minutes for a single [sample], or `null` if it carries
/// no onset signal.
///
///  * sleepDuration  -> local time-of-day of the onset timestamp, anchored.
///  * circadianTiming -> `value` interpreted as minutes-after-midnight, anchored.
double? _onsetMinutesForSample(HealthSample sample) {
  switch (sample.type) {
    case HealthSignalType.sleepDuration:
      final int mins = sample.timestamp.hour * 60 + sample.timestamp.minute;
      return _anchorOnset(mins.toDouble());
    case HealthSignalType.circadianTiming:
      // Normalize into [0, 1440) before anchoring so out-of-range inputs are
      // handled gracefully rather than thrown on.
      final double normalized =
          ((sample.value % _minutesPerDay) + _minutesPerDay) % _minutesPerDay;
      return _anchorOnset(normalized);
    case HealthSignalType.steps:
    case HealthSignalType.hrv:
    case HealthSignalType.restingHeartRate:
    case HealthSignalType.mood:
    case HealthSignalType.sleepRegularity:
      return null;
  }
}

/// Anchors a minutes-after-midnight onset onto the continuous "sleep day" scale:
/// pre-noon onsets (early morning) are shifted to the following night by adding
/// a full day, so a 23:30 and a 00:30 bedtime sit ~60 minutes apart.
double _anchorOnset(double minutesAfterMidnight) =>
    minutesAfterMidnight < _noonMinutes
        ? minutesAfterMidnight + _minutesPerDay
        : minutesAfterMidnight;

/// Value used to feed a baseline for a single sample.
///
/// For `sleepDuration` the baseline statistic is over anchored ONSET timing
/// (regularity), matching the Tier-1 sleep signal. For `circadianTiming` it is
/// the anchored onset. For every other signal it is the raw value.
double? _baselineValueForSample(HealthSample s) {
  switch (s.type) {
    case HealthSignalType.sleepDuration:
    case HealthSignalType.circadianTiming:
      return _onsetMinutesForSample(s);
    case HealthSignalType.steps:
    case HealthSignalType.hrv:
    case HealthSignalType.restingHeartRate:
    case HealthSignalType.mood:
    case HealthSignalType.sleepRegularity:
      return s.value;
  }
}

/// Reduces a single day's values to one representative number for the given
/// [signal]: SUM for steps, MEDIAN for sleep onset, MEAN otherwise.
double _reduceDay(HealthSignalType signal, List<double> dayValues) {
  switch (signal) {
    case HealthSignalType.steps:
      return dayValues.reduce((a, b) => a + b);
    case HealthSignalType.sleepDuration:
    case HealthSignalType.circadianTiming:
      return _median(dayValues);
    case HealthSignalType.hrv:
    case HealthSignalType.restingHeartRate:
    case HealthSignalType.mood:
    case HealthSignalType.sleepRegularity:
      return _mean(dayValues);
  }
}

/// Arithmetic mean of a non-empty list.
double _mean(List<double> xs) {
  double sum = 0;
  for (final x in xs) {
    sum += x;
  }
  return sum / xs.length;
}

/// Mean of [xs], or `null` when empty.
double? _meanOrNull(List<double> xs) => xs.isEmpty ? null : _mean(xs);

/// Population standard deviation (divides by N) of a non-empty list.
///
/// Population (not sample) variance is used consistently across the engine: we
/// are describing the spread of the user's own observed values, not estimating a
/// wider population, and it keeps known-input/known-output tests exact.
double _populationStdDev(List<double> xs) {
  final double m = _mean(xs);
  double sumSq = 0;
  for (final x in xs) {
    final double d = x - m;
    sumSq += d * d;
  }
  return math.sqrt(sumSq / xs.length);
}

/// Median of a non-empty list (mean of the two middle values when even).
double _median(List<double> xs) {
  final List<double> sorted = List<double>.from(xs)..sort();
  final int n = sorted.length;
  final int mid = n ~/ 2;
  if (n.isOdd) return sorted[mid];
  return (sorted[mid - 1] + sorted[mid]) / 2.0;
}
