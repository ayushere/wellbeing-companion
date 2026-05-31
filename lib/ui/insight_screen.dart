// Insight (reflection) screen.
//
// Renders an [InsightOutcome] produced by [InsightService] (the safety gate
// already ran inside the service — this screen only displays cleared text):
//  * crisisDetected -> prominently show the static 988 message, no insight.
//  * usedFallback   -> show the static safe fallback plainly (no alarm).
//  * otherwise      -> show insight.text + transparency chips naming the
//                      user's own signals that drove it.
//
// An always-on short disclaimer and an always-available 988 banner are present.

import 'package:flutter/material.dart';

import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/insight/insight_service.dart';
import 'package:wellbeing_companion/ui/widgets.dart';

/// Displays a single [InsightOutcome]. Pure presentation — no generation or
/// safety logic lives here (that is [InsightService]'s job).
class InsightScreen extends StatelessWidget {
  const InsightScreen({super.key, required this.outcome});

  final InsightOutcome outcome;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Your reflection')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: _body(context),
                ),
              ),
            ),
            const DisclaimerFooter(),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (outcome.crisisDetected) {
      return const _CrisisBody();
    }
    final insight = outcome.insight;
    if (insight == null) {
      // Defensive: a non-crisis outcome always carries an insight.
      return const SizedBox.shrink();
    }
    return _InsightBody(
      text: insight.text,
      drivers: insight.drivers,
      usedFallback: outcome.usedFallback,
    );
  }
}

class _CrisisBody extends StatelessWidget {
  const _CrisisBody();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('You are not alone', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        // Exact static 988 text, prominently shown.
        const CrisisBanner(prominent: true),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Reaching out is a strong step. The 988 line is free, confidential, '
            'and available any time.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }
}

class _InsightBody extends StatelessWidget {
  const _InsightBody({
    required this.text,
    required this.drivers,
    required this.usedFallback,
  });

  final String text;
  final List<HealthSignalType> drivers;
  final bool usedFallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              text,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w400, height: 1.4),
            ),
          ),
        ),
        if (drivers.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            'Based on your own signals',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in drivers)
                Chip(
                  avatar: const Icon(Icons.insights, size: 16),
                  label: Text(signalLabel(d)),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        // Always-available 988 resource (quiet, not inferred from signals).
        const CrisisBanner(),
      ],
    );
  }
}
