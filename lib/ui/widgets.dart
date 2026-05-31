// Shared UI building blocks for the wellbeing companion.
//
// Centralizes the load-bearing static safety copy and a couple of small,
// reused widgets so every screen surfaces them identically.
//
// CRITICAL: the disclaimer strings below are STATIC, PROTECTIVE legal language.
// They intentionally contain the words "diagnose"/"treat" and must NEVER be
// passed through SafetyFilter (only dynamic LLM output is filtered). They are
// rendered verbatim.

import 'package:flutter/material.dart';

import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/safety/crisis_detector.dart';

/// The full static legal disclaimer shown at onboarding. Verbatim, never
/// filtered (it deliberately contains protective "diagnose"/"treat" language).
const String kLegalDisclaimer =
    'This app is not a medical device and does not diagnose, treat, cure, or '
    'prevent any medical condition. Consult a healthcare professional for '
    'medical concerns.';

/// The short always-on footer disclaimer shown on data/insight screens.
const String kShortDisclaimer = 'AI reflection · not a medical device';

/// Plain, neutral label for a signal (no condition names, no medical terms).
/// Used by the transparency chips and the dashboard.
String signalLabel(HealthSignalType signal) {
  switch (signal) {
    case HealthSignalType.sleepDuration:
      return 'sleep duration';
    case HealthSignalType.sleepRegularity:
      return 'sleep regularity';
    case HealthSignalType.circadianTiming:
      return 'circadian timing';
    case HealthSignalType.steps:
      return 'steps';
    case HealthSignalType.hrv:
      return 'heart-rate variability';
    case HealthSignalType.restingHeartRate:
      return 'resting heart rate';
    case HealthSignalType.mood:
      return 'mood';
  }
}

/// A small, always-on footer reminding the user this is an AI reflection and
/// not a medical device. Static copy — never filtered.
class DisclaimerFooter extends StatelessWidget {
  const DisclaimerFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.info_outline,
            size: 14,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              kShortDisclaimer,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline),
            ),
          ),
        ],
      ),
    );
  }
}

/// An always-available, calm banner pointing to the 988 line. This is STATIC
/// safety information (never inferred from health signals) and uses the exact
/// [CrisisDetector.crisisMessage988] text.
class CrisisBanner extends StatelessWidget {
  const CrisisBanner({super.key, this.prominent = false});

  /// When true, renders larger/emphasized (used after explicit crisis language
  /// is typed). When false, a quiet always-on resource.
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      color: prominent ? scheme.errorContainer : scheme.surfaceContainerHighest,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.support_agent,
              color: prominent
                  ? scheme.onErrorContainer
                  : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                CrisisDetector.crisisMessage988,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: prominent ? FontWeight.w600 : FontWeight.w400,
                  color: prominent
                      ? scheme.onErrorContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
