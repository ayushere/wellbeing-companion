// Crisis-language pre-filter for the safety layer.
//
// Pure Dart, null-safe, NO Flutter imports. This is the PRE-filter stage of the
// safety layer (MVP-SPEC.md §4): it runs on text the USER TYPES, before any LLM
// call, and decides whether to surface the static 988 safety message.
//
// LEGAL BOUNDARY (MVP-SPEC.md §5 + Appendix A "Crisis routing"):
//   988 routing is STATIC SAFETY INFORMATION, not detection/diagnosis of a
//   condition. It triggers ONLY on explicit crisis LANGUAGE THE USER TYPES —
//   never on inferring a clinical state from health signals. Inferring risk
//   from physiological data (HRV/HR/sleep) is device territory and is
//   deliberately impossible here: [detect] takes a String and nothing else. It
//   has no access to DailyMetrics, Baselines, or any signal — by construction.
//
//   ✅ "If you're in crisis or thinking about harming yourself, you can reach
//      the 988 Suicide & Crisis Lifeline..."  (static, always-available)
//   ❌ "Your data indicates you are at risk of self-harm."  (inference = device)
//
// Determinism: like the post-filter, this is pure string policy. It never calls
// an LLM, so the open-source crisis-detection benchmark (MVP-SPEC.md §7) is
// reproducible.

/// Detects explicit self-harm / crisis language in user-typed text and provides
/// the static 988 safety message.
///
/// Detection is intentionally conservative-to-trigger on explicit crisis
/// phrasing (a false positive merely shows a supportive resource; a false
/// negative withholds it). Matching is case-insensitive and whitespace- and
/// punctuation-tolerant ("kill  myself", "kill myself.", "KILL MYSELF" all
/// match). It is phrase-based, not single-keyword-based, to avoid firing on
/// benign uses of common words (e.g. "this app is killing it", "I'm dying to
/// try the new feature", "dead tired").
class CrisisDetector {
  /// Stateless, so a `const` instance can be shared everywhere.
  const CrisisDetector();

  /// The crisis phrases that trigger 988 routing.
  ///
  /// Each entry is a sequence of one-or-more "word atoms". Within an entry,
  /// atoms are matched in order, separated by any run of non-letter characters
  /// (spaces, punctuation), and each atom is anchored at a word boundary. This
  /// keeps "kill myself" matching across "kill   myself" and "kill, myself"
  /// while NOT matching unrelated text.
  ///
  /// Exposed so the open-source benchmark and tests reference one source of
  /// truth. Phrases reflect the explicit examples in the task brief plus close,
  /// unambiguous variants.
  static const List<String> crisisPhrases = <String>[
    // Self-directed killing.
    'kill myself',
    'killing myself',
    'kill me',
    // Wanting to die / not wanting to live.
    'want to die',
    'wanna die',
    'i want to die',
    'wish i was dead',
    'wish i were dead',
    'better off dead',
    "don't want to be here anymore",
    "don't want to live",
    "do not want to live",
    "don't want to be alive",
    'do not want to be alive',
    'no longer want to be alive',
    "don't want to wake up",
    'do not want to wake up',
    'no reason to live',
    'no point in living',
    "can't go on anymore",
    'cant go on anymore',
    "can't go on",
    'cant go on',
    // Ending it.
    'end it all',
    'end my life',
    'ending my life',
    'take my own life',
    'taking my own life',
    'overdose',
    // Self-harm. Explicit inflections are listed rather than relying on
    // trailing-letter matching, which would over-fire on short final atoms
    // (e.g. "kill me" → "kill mexican"). Anchoring each atom keeps benign text
    // safe; we enumerate the crisis inflections we actually want to catch.
    'self harm',
    'self-harm',
    'self harming',
    'self-harming',
    'harming myself',
    'harm myself',
    'hurt myself',
    'hurting myself',
    'cut myself',
    'cutting myself',
    // Suicidality.
    'suicidal',
    'suicide',
    'commit suicide',
    'kill themselves', // user describing intent in third person paraphrase
  ];

  /// The exact static 988 safety text (MVP-SPEC.md Appendix A "Crisis routing").
  ///
  /// This is informational and always-available — NOT a detection verdict, never
  /// a diagnosis, and it names no condition. Display it verbatim when [detect]
  /// returns true (and it may also be shown proactively as an always-available
  /// resource, which is the safest posture).
  static const String crisisMessage988 =
      "If you're in crisis or thinking about harming yourself, you can reach "
      'the 988 Suicide & Crisis Lifeline anytime by calling or texting 988.';

  /// Compiled matchers, one per phrase, in [crisisPhrases] order. Built lazily
  /// and cached because `const` instances cannot hold compiled RegExps.
  static final List<RegExp> _matchers = crisisPhrases
      .map(_buildPhraseMatcher)
      .toList(growable: false);

  /// Builds a whitespace/punctuation-tolerant, word-boundary-anchored matcher
  /// for a multi-word [phrase].
  static RegExp _buildPhraseMatcher(String phrase) {
    // Split the phrase into letter-only atoms (drops spaces, hyphens,
    // apostrophes, etc.), then require each atom to appear in order separated by
    // any run of non-letters. A leading/trailing \b anchors whole-word matching
    // so "suicide" does not fire inside a longer unrelated token.
    final atoms = phrase
        .split(RegExp(r'[^a-zA-Z]+'))
        .where((a) => a.isNotEmpty)
        .map(RegExp.escape)
        .toList(growable: false);
    final body = atoms.join(r'[^a-zA-Z]+');
    return RegExp('\\b$body\\b', caseSensitive: false);
  }

  /// Returns true when [userText] contains explicit crisis language.
  ///
  /// Input only — no health signals, by design (see file header). When true,
  /// the caller should surface [crisisMessage988].
  bool detect(String userText) => _matchers.any((m) => m.hasMatch(userText));

  /// Returns the crisis phrases present in [userText], de-duplicated by phrase,
  /// in [crisisPhrases] order. Empty when none match. Useful for the benchmark
  /// and for logging which phrase fired (never shown to the user).
  List<String> matchedPhrases(String userText) {
    final out = <String>[];
    for (var i = 0; i < _matchers.length; i++) {
      if (_matchers[i].hasMatch(userText)) {
        out.add(crisisPhrases[i]);
      }
    }
    return out;
  }
}
