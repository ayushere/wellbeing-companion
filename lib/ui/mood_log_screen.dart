// Mood log screen.
//
// A 1..5 self-report with an optional note. Saved via [MoodLogsNotifier.add]
// (encrypted at rest in the storage layer). The note is run through
// [CrisisDetector] — purely on text the USER TYPES — and if it fires, the
// static 988 message is surfaced. Mood is never inferred from signals.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/safety/crisis_detector.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/ui/widgets.dart';

/// Lets the user self-log a mood score (1..5) and an optional note.
class MoodLogScreen extends ConsumerStatefulWidget {
  const MoodLogScreen({super.key});

  @override
  ConsumerState<MoodLogScreen> createState() => _MoodLogScreenState();
}

class _MoodLogScreenState extends ConsumerState<MoodLogScreen> {
  int _score = 3;
  final TextEditingController _note = TextEditingController();
  final CrisisDetector _crisis = const CrisisDetector();
  bool _showCrisis = false;
  bool _saving = false;

  static const List<String> _faces = <String>['😣', '🙁', '😐', '🙂', '😄'];

  /// Plain-language screen-reader labels for scores 1..5. No medical or
  /// condition terms — wellbeing language only.
  static const List<String> _faceLabels = <String>[
    'Feeling very low, 1 of 5',
    'Feeling low, 2 of 5',
    'Neutral, 3 of 5',
    'Feeling good, 4 of 5',
    'Feeling very good, 5 of 5',
  ];

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// Selects a mood [score] (1..5) and announces the change so assistive
  /// technology hears the new value without relying on the visual readout.
  void _selectScore(int score) {
    setState(() => _score = score);
    // sendAnnouncement (replacing the deprecated SemanticsService.announce)
    // needs the FlutterView; State.context provides it during the tap handler.
    SemanticsService.sendAnnouncement(
      View.of(context),
      'Mood rating $score of 5',
      TextDirection.ltr,
    );
  }

  Future<void> _save() async {
    final note = _note.text.trim();

    // Crisis check runs on USER-TYPED text only (never on signals). Recompute
    // each save so the flag never stays stuck from a prior attempt.
    final crisis = note.isNotEmpty && _crisis.detect(note);
    setState(() {
      _showCrisis = crisis;
      _saving = true;
    });

    // Persisting can throw under the production SecureAppStorage (a Keychain /
    // Keystore write can fail). Guard it so the Save button never strands and
    // the user learns the entry did not save — while still surfacing the 988
    // resource below regardless of the outcome.
    var saved = false;
    try {
      await ref.read(moodLogsProvider.notifier).add(
            MoodLog(
              timestamp: DateTime.now(),
              score: _score,
              note: note.isEmpty ? null : note,
            ),
          );
      saved = true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save right now. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }

    if (!mounted) return;

    if (crisis) {
      // Surface the 988 resource PROMINENTLY (a modal the user must dismiss)
      // rather than relying on an in-page banner that may be off-screen
      // (MVP-SPEC.md §5 / Appendix A crisis routing). This shows even when the
      // save failed — the safety resource must never depend on persistence.
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.support_agent),
          title: const Text('Support is available'),
          content: const Text(CrisisDetector.crisisMessage988),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }

    // Only leave once the entry is safely stored. On failure we keep the user
    // here with their note intact so they can retry.
    if (saved && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('How are you feeling?')),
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
                      if (_showCrisis) const CrisisBanner(prominent: true),
                      Text(
                        'Tap how you feel right now',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 16),
                      Semantics(
                        container: true,
                        label: 'Mood rating, 1 to 5',
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 1; i <= 5; i++)
                              _FaceButton(
                                emoji: _faces[i - 1],
                                label: _faceLabels[i - 1],
                                selected: _score == i,
                                onTap: () => _selectScore(i),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Center(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            '$_score / 5',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      TextField(
                        controller: _note,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: 'Add a note (optional)',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _saving ? null : _save,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: _saving
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Text('Save'),
                          ),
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
    );
  }
}

class _FaceButton extends StatelessWidget {
  const _FaceButton({
    required this.emoji,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String emoji;

  /// Plain-language screen-reader label (e.g. 'Feeling good, 4 of 5').
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(40),
        // Guarantee a >=48x48 tap target (WCAG 2.5.5 / Material minimum),
        // independent of glyph size or text scale.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
              color: selected
                  ? theme.colorScheme.primaryContainer
                  : Colors.transparent,
            ),
            // The raw glyph carries no accessible meaning — the enclosing
            // Semantics provides the plain-text label instead. FittedBox keeps
            // it from overflowing at large text scales.
            child: ExcludeSemantics(
              child: FittedBox(
                child: Text(emoji, style: const TextStyle(fontSize: 28)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
