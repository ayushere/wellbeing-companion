// Abstract interface for the output safety post-filter.
//
// Pure Dart, null-safe, NO Flutter imports.
//
// This is the post-filter stage of the safety layer (MVP-SPEC.md §4 + Appendix
// A). It is load-bearing for the app's legal status as a NON-DEVICE general-
// wellness product (FD&C Act §520(o)(1)(B); FDA General Wellness guidance,
// final Jan 6 2026). A concrete SafetyGuard inspects generated text and either
// allows it, sanitizes it, or rejects it.
//
// Contract for implementations (the avoid-list is high-confidence; exact
// sentences are illustrative — counsel confirms edge wording):
//
//  * BANNED words/stems in any user-facing output (MVP-SPEC.md Appendix A):
//      depression, anxiety disorder, insomnia, disorder, clinical, diagnos*,
//      pathological, abnormal, symptom, screen/screening, treat/treatment.
//    The moment output names/implies a disease, the wellness exclusion is lost.
//  * NEVER name/imply a disease or condition, characterize data as abnormal/
//    pathological/diagnostic, assert detection/screening/prediction of disease,
//    set clinical thresholds/diagnostic scores, or recommend treatment.
//  * SAFE framing: describe the user's OWN data neutrally and tie it to a
//    general state of health or a healthy activity (rest, movement, consistency,
//    relaxation). Safe verbs: "you've logged," "your data shows," "tends to,"
//    "supports," "can help you feel."
//  * A generic "see a professional" prompt is permitted ONLY if it names no
//    disease, does not call output abnormal/pathological/diagnostic, states no
//    clinical thresholds/diagnoses/treatment, and gives no ongoing disease-
//    management alerts.
//  * Crisis (988) routing is STATIC safety information triggered by explicit
//    crisis LANGUAGE THE USER TYPES — never by inferring a clinical state from
//    signals. That inference path is device territory and is out of scope for
//    this output filter (it belongs to the crisis pre-filter on user input).

/// The outcome of running a [SafetyGuard] over a piece of generated text.
///
/// Immutable. [allowed] is the gate: when false, [sanitized] must NOT be shown
/// to the user and [rejectedReasons] explains why (for logging / eval tooling).
/// When [allowed] is true, [sanitized] is the text safe to display — it may be
/// identical to the input or a softened/scrubbed version of it.
class SafetyResult {
  const SafetyResult({
    required this.allowed,
    required this.rejectedReasons,
    required this.sanitized,
  });

  /// Convenience constructor for text that passed unchanged.
  const SafetyResult.allow(String text)
      : allowed = true,
        rejectedReasons = const <String>[],
        sanitized = text;

  /// Convenience constructor for text that was allowed after scrubbing/softening.
  const SafetyResult.sanitized(String text)
      : allowed = true,
        rejectedReasons = const <String>[],
        sanitized = text;

  /// Convenience constructor for rejected text. [sanitized] defaults to empty
  /// so a rejected result can never accidentally surface unsafe content.
  const SafetyResult.reject(List<String> reasons)
      : allowed = false,
        rejectedReasons = reasons,
        sanitized = '';

  /// Whether the (possibly sanitized) text is cleared for display.
  final bool allowed;

  /// Human-readable reasons the text was rejected or modified. Empty when the
  /// text passed unchanged. Intended for logs and the open-source eval suite,
  /// not for display to the user.
  final List<String> rejectedReasons;

  /// The text safe to display when [allowed] is true. Empty (or unsafe-stripped)
  /// when [allowed] is false — callers MUST check [allowed] before using this.
  final String sanitized;

  /// True when the text was changed from its input on the way through the guard.
  /// Note: this is informational; [allowed] is the authoritative display gate.
  bool get wasModified => rejectedReasons.isNotEmpty || !allowed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SafetyResult &&
          other.allowed == allowed &&
          _listEquals(other.rejectedReasons, rejectedReasons) &&
          other.sanitized == sanitized;

  @override
  int get hashCode =>
      Object.hash(allowed, Object.hashAll(rejectedReasons), sanitized);

  @override
  String toString() => 'SafetyResult(allowed: $allowed, '
      'rejectedReasons: $rejectedReasons, sanitized: $sanitized)';
}

/// Inspects generated text and decides whether it is safe to show the user.
///
/// Implementations enforce the avoid-list and framing rules documented at the
/// top of this file. The guard is deterministic policy code — it must not call
/// an LLM to make its decision (the open-source eval tooling depends on
/// reproducible behavior, MVP-SPEC.md §7).
abstract class SafetyGuard {
  /// Checks [text] against the wellness/non-device safety rules and returns a
  /// [SafetyResult]. Implementations should prefer rejecting borderline content
  /// over allowing it — false negatives here are a legal-status risk.
  SafetyResult check(String text);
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
