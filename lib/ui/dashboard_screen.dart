// Dashboard screen.
//
// Shows today's neutral metrics + a recent trend, an always-on short
// disclaimer, an always-available 988 banner, and a button to generate today's
// reflection. Framing is strictly neutral: numbers are the user's own readings,
// never labeled good/bad/high/low-as-warning.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/ui/insight_screen.dart';
import 'package:wellbeing_companion/ui/mood_log_screen.dart';
import 'package:wellbeing_companion/ui/settings_screen.dart';
import 'package:wellbeing_companion/ui/widgets.dart';

/// The app's home after consent. Watches the deterministic dashboard data and
/// offers reflection generation.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  // Optional free-text the user can add before reflecting. Routed through the
  // crisis pre-filter inside InsightService at generation time (no LLM call on
  // the crisis path). Controller is disposed below to avoid a leak.
  final TextEditingController _askController = TextEditingController();

  @override
  void dispose() {
    _askController.dispose();
    super.dispose();
  }

  Future<void> _generate(BuildContext context, WidgetRef ref) async {
    final config = ref.read(backendConfigProvider);
    // PER-USE consent at the point of transmission (MVP-SPEC.md §3, Apple
    // 5.1.2, FTC Health Breach Rule): if the selected backend sends data
    // off-device (a cloud API, or a remote self-hosted endpoint), confirm EACH
    // time before any health-derived data leaves the device.
    if (config.sendsDataOffDevice) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Send data off your device?'),
          content: const Text(
            'Generating this reflection will send your locally-computed '
            'numbers (sleep timing, steps, heart-rate variability, resting '
            'heart rate, mood scores and dates, recent trends, and any mood '
            'notes) to your configured endpoint.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Send and reflect'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    // Optional user text → crisis pre-filter inside InsightService (no LLM call
    // on the crisis path). Empty/whitespace becomes null so the service skips
    // the crisis check entirely.
    final text = _askController.text.trim();
    await ref
        .read(insightControllerProvider.notifier)
        .generate(userText: text.isEmpty ? null : text);
    if (!context.mounted) return;
    final state = ref.read(insightControllerProvider);
    // Surface generation errors (e.g. on-device model not installed) instead of
    // silently doing nothing on the default path.
    if (state.hasError) {
      final messenger = ScaffoldMessenger.of(context);
      // Dart prefixes a StateError's message with 'Bad state: '. Strip it so the
      // user sees the human message, not Dart's internal label.
      final raw = state.error.toString();
      final message =
          raw.startsWith('Bad state: ') ? raw.substring('Bad state: '.length) : raw;
      // First-run on-device UX: the default 'gemma' backend has no model
      // installed, so the first reflection throws a "not installed" StateError.
      // Detect that case and offer a one-tap route to Settings (where the model
      // is downloaded) instead of a dead-end error.
      final lower = message.toLowerCase();
      final isModelMissing =
          lower.contains('not installed') || lower.contains('model');
      if (isModelMissing) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(message),
            action: SnackBarAction(
              label: 'Settings',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
            ),
          ),
        );
        return;
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not generate a reflection: $message'),
        ),
      );
      return;
    }
    final outcome = state.value;
    if (outcome != null && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => InsightScreen(outcome: outcome),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final dataAsync = ref.watch(dashboardDataProvider);
    final insightState = ref.watch(insightControllerProvider);
    final generating = insightState.isLoading;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Today'),
        actions: [
          IconButton(
            tooltip: 'Log mood',
            icon: const Icon(Icons.mood),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const MoodLogScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Always-available crisis resource (static, never inferred).
                      const CrisisBanner(),
                      const SizedBox(height: 8),
                      dataAsync.when(
                        loading: () => const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                        error: (e, _) => _DataErrorView(
                          error: e,
                          onRetry: () =>
                              ref.invalidate(dashboardDataProvider),
                        ),
                        data: (data) => _MetricsView(data: data),
                      ),
                      const SizedBox(height: 16),
                      // Optional free-text. Passed as userText into generate(),
                      // where InsightService runs the crisis pre-filter on it
                      // first (988 path, no LLM call) before any reflection.
                      TextField(
                        controller: _askController,
                        minLines: 1,
                        maxLines: 3,
                        textInputAction: TextInputAction.newline,
                        decoration: const InputDecoration(
                          labelText: 'Anything on your mind? (optional)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const DisclaimerFooter(),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: generating ? null : () => _generate(context, ref),
        icon: generating
            ? const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.auto_awesome),
        label: Text(generating ? 'Reflecting…' : 'Reflect on today'),
      ),
    );
  }
}

class _DataErrorView extends StatelessWidget {
  const _DataErrorView({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A denied health-access grant is an expected, calm state — not a crash.
    // Render a non-alarming message rather than dumping the raw exception.
    final message = error is HealthAccessDeniedException
        ? 'Health access was not granted. You can enable it in your device '
            'settings, then try again.'
        : 'Could not load your data: $error';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}

class _MetricsView extends StatelessWidget {
  const _MetricsView({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = data.today;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("Today's signals", style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        if (!today.hasAnyMetric)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No signals recorded yet for today.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          )
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (today.stepCount != null)
                _MetricTile(
                  icon: Icons.directions_walk,
                  label: signalLabel(HealthSignalType.steps),
                  value: '${today.stepCount}',
                ),
              if (today.sleepVariability != null)
                _MetricTile(
                  icon: Icons.bedtime_outlined,
                  label: signalLabel(HealthSignalType.sleepRegularity),
                  value: '${today.sleepVariability!.toStringAsFixed(0)} min',
                ),
              if (today.circadianDriftMinutes != null)
                _MetricTile(
                  icon: Icons.schedule,
                  label: signalLabel(HealthSignalType.circadianTiming),
                  value:
                      '${today.circadianDriftMinutes!.toStringAsFixed(0)} min',
                ),
              if (today.hrvMs != null)
                _MetricTile(
                  icon: Icons.favorite_outline,
                  label: signalLabel(HealthSignalType.hrv),
                  value: '${today.hrvMs!.toStringAsFixed(0)} ms',
                ),
              if (today.restingHr != null)
                _MetricTile(
                  icon: Icons.monitor_heart_outlined,
                  label: signalLabel(HealthSignalType.restingHeartRate),
                  value: '${today.restingHr!.toStringAsFixed(0)} bpm',
                ),
              if (today.moodScore != null)
                _MetricTile(
                  icon: Icons.mood,
                  label: signalLabel(HealthSignalType.mood),
                  value: today.moodScore!.toStringAsFixed(1),
                ),
            ],
          ),
        const SizedBox(height: 24),
        Text('Recent trends', style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        if (data.deltas.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Not enough data yet to show a trend.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          )
        else
          for (final d in data.deltas) _TrendTile(delta: d),
        const SizedBox(height: 80), // room for the FAB
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 160,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(height: 8),
              Text(value, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                label,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.outline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrendTile extends StatelessWidget {
  const _TrendTile({required this.delta});

  final TrendDelta delta;

  // Neutral direction word + icon. No good/bad coloring.
  (IconData, String) _direction() {
    switch (delta.direction) {
      case TrendDirection.rising:
        return (Icons.trending_up, 'rising');
      case TrendDirection.falling:
        return (Icons.trending_down, 'falling');
      case TrendDirection.steady:
        return (Icons.trending_flat, 'steady');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, word) = _direction();
    return Card(
      child: ListTile(
        leading: Icon(icon, color: theme.colorScheme.onSurfaceVariant),
        title: Text(signalLabel(delta.signal)),
        subtitle: Text(
          '$word — from ${delta.previousValue.toStringAsFixed(0)} '
          'to ${delta.currentValue.toStringAsFixed(0)}',
        ),
      ),
    );
  }
}
