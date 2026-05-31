// The context builder: turns the user's own deterministic metrics into a
// compact, neutral, structured user prompt for the reflective-insight LLM.
//
// Pure Dart, null-safe, NO Flutter imports.
//
// Where this sits (MVP-SPEC.md §4): the deterministic derived-metrics engine
// computes the numbers; THIS layer assembles those numbers into the user prompt;
// the safety layer's system prompt (system_prompt.dart) frames the model, and
// the SafetyGuard post-filter scrubs the model's OUTPUT. This file does NO
// interpretation — it only lays out the user's own data for the model to reflect
// on. All personalization is inference-time context assembly (MVP-SPEC.md §3) —
// there is no fine-tuning anywhere in this app.
//
// Two hard properties this builder must hold:
//   * DETERMINISTIC — identical input always yields byte-identical output. No
//     DateTime.now(), no locale-dependent or hash-ordered iteration, fixed field
//     order, fixed number formatting. The open-source eval suite depends on it.
//   * NEUTRAL — the builder's own scaffolding text names no disease, sets no
//     threshold, and uses none of the banned stems. It states the numbers and
//     plain trend words ("rising"/"falling"/"steady") and nothing more. It never
//     labels a reading as good, bad, high, low-as-a-warning, or unusual.
//
// Transparency (MVP-SPEC.md Appendix A): the prompt explicitly lists WHICH of
// the user's signals are present so the resulting insight can name its drivers.

import 'package:wellbeing_companion/domain/models.dart';

/// Assembles a compact, structured, neutral description of the user's recent
/// data for the LLM to reflect on.
///
/// [today] carries the locally-computed metrics for the most recent day.
/// [baseline] is one rolling per-signal baseline (a neutral descriptive
/// statistic, never a threshold). [deltas] are recent trend changes. [recentMoods]
/// are the user's self-logged mood entries. Output is deterministic for fixed
/// input and contains no interpretation — just the data and plain trend language.
String buildUserPrompt(
  DailyMetrics today,
  Baseline baseline,
  List<TrendDelta> deltas,
  List<MoodLog> recentMoods,
) {
  final buffer = StringBuffer()
    ..writeln(
        "Below is this person's own wellbeing data, already computed locally on "
        'their device. Reflect only on what is listed here. Each section names '
        'the signals it covers so your reflection can point back to them.')
    ..writeln();

  _writeToday(buffer, today);
  buffer.writeln();
  _writeBaseline(buffer, baseline);
  buffer.writeln();
  _writeTrends(buffer, deltas);
  buffer.writeln();
  _writeMoods(buffer, recentMoods);

  return buffer.toString().trimRight();
}

// ---------------------------------------------------------------------------
// Sections
// ---------------------------------------------------------------------------

void _writeToday(StringBuffer b, DailyMetrics today) {
  b.writeln('== Today (${_date(today.date)}) ==');

  if (!today.hasAnyMetric) {
    b.writeln('No signals were recorded for today.');
    return;
  }

  // Fixed field order keeps output deterministic.
  final present = <String>[];
  if (today.sleepVariability != null) present.add('sleep regularity');
  if (today.circadianDriftMinutes != null) present.add('circadian timing');
  if (today.stepCount != null) present.add('steps');
  if (today.hrvMs != null) present.add('heart-rate variability');
  if (today.restingHr != null) present.add('resting heart rate');
  if (today.moodScore != null) present.add('logged mood');

  b.writeln('Signals present today: ${present.join(', ')}.');

  if (today.sleepVariability != null) {
    b.writeln('- Sleep regularity (day-to-day variation in sleep): '
        '${_num(today.sleepVariability!)} min.');
  }
  if (today.circadianDriftMinutes != null) {
    final drift = today.circadianDriftMinutes!;
    final whichWay = drift > 0
        ? 'later'
        : drift < 0
            ? 'earlier'
            : 'unchanged';
    b.writeln('- Circadian timing vs recent norm: '
        '${_signed(drift)} min ($whichWay than usual).');
  }
  if (today.stepCount != null) {
    b.writeln('- Steps: ${today.stepCount}.');
  }
  if (today.hrvMs != null) {
    b.writeln('- Heart-rate variability: ${_num(today.hrvMs!)} ms.');
  }
  if (today.restingHr != null) {
    b.writeln('- Resting heart rate: ${_num(today.restingHr!)} bpm.');
  }
  if (today.moodScore != null) {
    b.writeln('- Logged mood (self-reported, 1 = very low to 5 = very good): '
        '${_num(today.moodScore!)}.');
  }
}

void _writeBaseline(StringBuffer b, Baseline baseline) {
  b
    ..writeln('== Rolling baseline ==')
    ..writeln(
        "This is the person's own recent average for one signal over a rolling "
        'window — a plain description of their usual range, not a target or a '
        'cutoff.')
    ..writeln('- ${_signalLabel(baseline.signal)}: '
        'recent average ${_num(baseline.mean)} '
        '(typical spread ${_num(baseline.standardDeviation)}) '
        'over ${baseline.windowDays} days, '
        'from ${baseline.sampleCount} readings.');
}

void _writeTrends(StringBuffer b, List<TrendDelta> deltas) {
  b.writeln('== Recent trends ==');
  if (deltas.isEmpty) {
    b.writeln('No recent trend data.');
    return;
  }
  // Input order is preserved — deterministic for fixed input.
  for (final d in deltas) {
    final pct = d.percentChange == null
        ? ''
        : ', ${_signed(d.percentChange!)}%';
    b.writeln('- ${_signalLabel(d.signal)}: ${_direction(d.direction)}, '
        'from ${_num(d.previousValue)} to ${_num(d.currentValue)} '
        '(change ${_signed(d.delta)}$pct) '
        'between ${_date(d.from)} and ${_date(d.to)}.');
  }
}

void _writeMoods(StringBuffer b, List<MoodLog> recentMoods) {
  b.writeln('== Recent self-logged mood ==');
  if (recentMoods.isEmpty) {
    b.writeln('No mood entries logged recently.');
    return;
  }
  // Input order is preserved — deterministic for fixed input.
  for (final m in recentMoods) {
    final note = m.note?.trim();
    final noteText =
        (note == null || note.isEmpty) ? '' : ' — note: "$note"';
    b.writeln('- ${_date(m.timestamp)}: ${m.score}/5$noteText.');
  }
}

// ---------------------------------------------------------------------------
// Deterministic formatting helpers
// ---------------------------------------------------------------------------

/// Plain, neutral label for a signal. Names no condition and no medical term.
String _signalLabel(HealthSignalType signal) {
  switch (signal) {
    case HealthSignalType.sleepDuration:
      return 'Sleep duration';
    case HealthSignalType.sleepRegularity:
      return 'Sleep regularity';
    case HealthSignalType.circadianTiming:
      return 'Circadian timing';
    case HealthSignalType.steps:
      return 'Steps';
    case HealthSignalType.hrv:
      return 'Heart-rate variability';
    case HealthSignalType.restingHeartRate:
      return 'Resting heart rate';
    case HealthSignalType.mood:
      return 'Logged mood';
  }
}

/// Plain trend word. No interpretation of whether the direction is good or bad.
String _direction(TrendDirection direction) {
  switch (direction) {
    case TrendDirection.rising:
      return 'rising';
    case TrendDirection.falling:
      return 'falling';
    case TrendDirection.steady:
      return 'steady';
  }
}

/// Fixed-precision number formatting (one decimal) for deterministic output.
String _num(double v) => v.toStringAsFixed(1);

/// Signed fixed-precision number so direction reads unambiguously (e.g. "+35.0").
String _signed(double v) {
  final s = v.toStringAsFixed(1);
  return v >= 0 && !s.startsWith('+') ? '+$s' : s;
}

/// Locale-independent YYYY-MM-DD date for deterministic output.
String _date(DateTime d) {
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}
