// Concrete output post-filter for the safety layer.
//
// Pure Dart, null-safe, NO Flutter imports. This is the deterministic policy
// code that decides whether LLM-generated text is safe to show the user. It is
// the post-filter stage described in MVP-SPEC.md §4 + Appendix A and is
// LOAD-BEARING for the app's legal status as a NON-DEVICE general-wellness
// product (FD&C Act §520(o)(1)(B); FDA General Wellness guidance, final
// Jan 6 2026).
//
// The single hard rule it enforces: the moment user-facing output names or
// implies a disease / clinical concept, the general-wellness exclusion is lost.
// So this filter rejects any text containing a banned stem.
//
// Determinism is a contract requirement: the open-source eval suite
// (MVP-SPEC.md §7) depends on reproducible behavior, so this guard NEVER calls
// an LLM — it is pure string policy.

import 'package:wellbeing_companion/domain/safety_guard.dart';

/// A single banned-stem hit inside a piece of text.
///
/// [stem] is the entry from [SafetyFilter.bannedStems] that fired; [match] is
/// the exact substring of the input that tripped it (preserving the input's
/// original casing). Surfaced via [SafetyFilter.findBanned] for logging and the
/// open-source eval suite.
typedef BannedHit = ({String stem, String match});

/// Deterministic [SafetyGuard] that rejects text naming or implying a disease /
/// clinical concept.
///
/// Matching is case-insensitive and word-boundary aware: each banned stem must
/// begin at a word boundary, and trailing letters are allowed so a stem also
/// catches its inflections (e.g. the `depress` stem catches "depression",
/// "depressed", "depressive"). A stem in the *middle* of an unrelated word does
/// NOT fire — "retreat" is not flagged by the `treat` stem, and "therapist" is
/// not flagged at all.
class SafetyFilter implements SafetyGuard {
  /// Stateless, so a `const` instance can be shared everywhere.
  const SafetyFilter();

  /// The banned stems (MVP-SPEC.md Appendix A "Vocabulary rules").
  ///
  /// Exposed so tests and the eval suite reference exactly one source of truth.
  /// These are *stems*, not whole words: matching allows trailing letters, so
  /// each entry also covers its inflections. A few entries are deliberately
  /// broader than the spec's illustrative word so the Appendix A worked
  /// examples are all rejected, consistent with "prefer rejecting borderline
  /// content over allowing it":
  ///
  ///  * `depress`  — covers "depression" AND "depressed"/"depressive" (the
  ///                 Appendix A non-compliant phrase "may be depressed").
  ///  * `patholog` — covers "pathological" AND "pathology".
  ///  * `disorder` — covers "anxiety disorder", "mood disorder", "sleep
  ///                 disorder", and any bare "disorder". ("anxiety disorder" is
  ///                 kept as an explicit entry too, for traceability against the
  ///                 spec; it is subsumed by `disorder`.)
  ///
  /// Note: bare "anxiety" is intentionally NOT banned — only "anxiety disorder"
  /// (the condition) is. Plain emotion words ("anxious", "stress") are Category
  /// 1 wellness vocabulary.
  static const List<String> bannedStems = <String>[
    'depress', // depression, depressed, depressive, depressing
    'anxiety disorder', // also caught by 'disorder'; kept for traceability
    'insomnia',
    'disorder', // anxiety disorder, mood disorder, sleep disorder, ...
    'clinical', // clinical, clinically
    'diagnos', // diagnose, diagnosis, diagnostic, diagnosed
    'patholog', // pathological, pathology
    'abnormal', // abnormal, abnormality, abnormalities
    'symptom', // symptom, symptoms, symptomatic
    'screen', // screen, screening (disease screening)
    'treat', // treat, treatment, treating, treated
  ];

  /// Specific disease / condition NAMES that must never appear in user-facing
  /// output (the moment output names a condition, the general-wellness exclusion
  /// is lost — MVP-SPEC.md Appendix A, FDA review finding).
  ///
  /// [bannedStems] is the spec's illustrative vocabulary FLOOR; this list extends
  /// it with named conditions the stem list can't catch (e.g. "sleep apnea"
  /// trips none of the stems above). This is NOT an exhaustive medical
  /// dictionary — it cannot be — so it is a backstop. The system prompt
  /// (first-line defense) forbids naming ANY condition abstractly; this list
  /// catches the common ones deterministically if a model slips.
  ///
  /// Entries are vetted for low false-positive risk: each is distinctive enough
  /// that word-boundary matching won't fire inside an innocent word, and none
  /// appears in the system prompt, context builder, or the required "not a
  /// medical device" disclaimer (so generic words like "illness"/"condition"/
  /// "medical" are deliberately NOT here — they belong to protective language).
  static const List<String> conditionNames = <String>[
    'apnea', // sleep apnea
    'hypertension', // hypertensive
    'arrhythmia',
    'tachycardia',
    'bradycardia',
    'bipolar',
    'schizophreni', // schizophrenia, schizophrenic
    'psychosis',
    'psychotic',
    'ptsd',
    'adhd',
    'anorexia',
    'bulimia',
    'dementia',
    'alzheimer', // alzheimer's
    'epilepsy',
    'diabetes', // diabetic
  ];

  /// The full set of terms the filter rejects: the spec floor plus named
  /// conditions. Exposed so the eval suite can assert the complete policy.
  static const List<String> allBannedTerms = <String>[
    ...bannedStems,
    ...conditionNames,
  ];

  /// Compiled matchers, one per term, in [allBannedTerms] order.
  ///
  /// Pattern: a leading word boundary, the (regex-escaped) term, then any run of
  /// trailing letters to absorb inflections. Case-insensitive. Built lazily and
  /// cached — `const` instances can't hold compiled RegExps directly.
  static final List<RegExp> _matchers = allBannedTerms
      .map((stem) => RegExp(
            '\\b${RegExp.escape(stem)}[a-zA-Z]*',
            caseSensitive: false,
          ))
      .toList(growable: false);

  /// Returns every banned-term hit in [text], de-duplicated by term (a term is
  /// reported once even if it appears multiple times), in [allBannedTerms] order.
  ///
  /// Pure and side-effect free; safe to call from tests and eval tooling.
  List<BannedHit> findBanned(String text) {
    final hits = <BannedHit>[];
    for (var i = 0; i < _matchers.length; i++) {
      final match = _matchers[i].firstMatch(text);
      if (match != null) {
        hits.add((stem: allBannedTerms[i], match: match.group(0)!));
      }
    }
    return hits;
  }

  /// True when [text] contains at least one banned stem.
  bool containsBanned(String text) => _matchers.any((m) => m.hasMatch(text));

  @override
  SafetyResult check(String text) {
    final hits = findBanned(text);
    if (hits.isEmpty) {
      // Nothing in the avoid-list — the text passes through unchanged. We do not
      // attempt to soften clean wellness text; the system prompt already frames
      // generation, and silently rewriting safe output risks distorting it.
      return SafetyResult.allow(text);
    }

    // Banned content present. There is no trivially-safe scrub of a disease
    // claim (deleting "depression" from "you may have depression" leaves
    // incoherent, still-suggestive text), so we do NOT fabricate a sanitized
    // variant. Defense-in-depth: we use SafetyResult.reject(), which empties
    // `sanitized`, so the banned text can NEVER reach the user even if a caller
    // mistakenly reads `sanitized` without checking `allowed`. The original text
    // and the exact matched terms live in rejectedReasons, for logs / the
    // open-source eval suite only — never for display.
    final reasons = hits
        .map((h) =>
            'Banned term "${h.match}" (term "${h.stem}") names or implies a '
            'disease/clinical concept; this forfeits the general-wellness '
            '(non-device) exclusion.')
        .toList(growable: false);

    return SafetyResult.reject(reasons);
  }
}
