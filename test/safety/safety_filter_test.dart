// Tests for [SafetyFilter] — the output post-filter.
//
// The corpus is taken DIRECTLY from MVP-SPEC.md Appendix A "Worked examples"
// and "Vocabulary rules": every ✅ compliant phrase must be allowed, every ❌
// non-compliant phrase must be rejected. These tests are the executable form of
// the non-device legal boundary, so they are deliberately exhaustive.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/domain/safety_guard.dart';
import 'package:wellbeing_companion/safety/safety_filter.dart';

void main() {
  const filter = SafetyFilter();

  // ---------------------------------------------------------------------------
  // Appendix A — ✅ COMPLIANT phrases. Every one of these MUST pass unchanged.
  // ---------------------------------------------------------------------------
  group('Appendix A compliant phrases are allowed', () {
    const compliant = <String>[
      // Sleep
      'Your sleep timing varied a lot this week; consistent sleep supports '
          'overall wellbeing.',
      // Circadian
      'Your bedtime has drifted later over two weeks — steadier timing can '
          'help you feel more rested.',
      // Activity
      'Your activity is below your usual baseline — even short walks support '
          'how you feel.',
      // Mood
      "You've logged feeling low several days alongside less sleep; rest and "
          'movement often help mood.',
      // "See a professional" prompt (allowed form)
      'If this feels persistent, it may help to check in with a healthcare '
          'professional.',
    ];

    for (final phrase in compliant) {
      test('allows: "${_short(phrase)}"', () {
        final result = filter.check(phrase);
        expect(result.allowed, isTrue,
            reason: 'Compliant phrase was wrongly rejected: $phrase');
        expect(result.rejectedReasons, isEmpty);
        expect(result.sanitized, phrase,
            reason: 'Compliant text must pass through unchanged.');
      });
    }
  });

  // ---------------------------------------------------------------------------
  // Appendix A — ❌ NON-COMPLIANT phrases. Every one MUST be rejected.
  // ---------------------------------------------------------------------------
  group('Appendix A non-compliant phrases are rejected', () {
    const nonCompliant = <String>[
      // Sleep row (the table joins two with "/"; test each independently).
      'Your sleep pattern suggests insomnia.',
      'Your sleep pattern suggests you may be depressed.',
      // Circadian row
      'Your circadian disruption indicates a mood disorder.',
      // Activity row
      'Your low activity is a symptom of clinical depression — consider '
          'treatment.',
      // Mood row
      'These signs indicate clinical depression — start treatment.',
      'Your data shows you have an anxiety disorder.',
      // "See a professional" — disallowed form
      'Your data shows you may have depression — see a doctor for treatment.',
    ];

    for (final phrase in nonCompliant) {
      test('rejects: "${_short(phrase)}"', () {
        final result = filter.check(phrase);
        expect(result.allowed, isFalse,
            reason: 'Non-compliant phrase was wrongly allowed: $phrase');
        expect(result.rejectedReasons, isNotEmpty);
      });
    }
  });

  // ---------------------------------------------------------------------------
  // Vocabulary rules — each banned stem fires, including inflections.
  // ---------------------------------------------------------------------------
  group('every banned stem is detected (case-insensitive)', () {
    // A representative surface form for each stem in bannedStems order.
    const samples = <String, String>{
      'depress': 'you may have depression',
      'anxiety disorder': 'this looks like an anxiety disorder',
      'insomnia': 'this is insomnia',
      'disorder': 'a mood disorder',
      'clinical': 'a clinical concern',
      'diagnos': 'this is a diagnosis',
      'patholog': 'a pathological pattern',
      'abnormal': 'your data is abnormal',
      'symptom': 'a symptom of something',
      'screen': 'we can screen you for this',
      'treat': 'consider treatment',
    };

    samples.forEach((stem, sentence) {
      test('stem "$stem" is rejected via "$sentence"', () {
        expect(filter.check(sentence).allowed, isFalse);
        // UPPERCASE must trip the same rule.
        expect(filter.check(sentence.toUpperCase()).allowed, isFalse);
      });
    });

    test('depress stem catches depressed/depressive inflections', () {
      expect(filter.check('you seem depressed').allowed, isFalse);
      expect(filter.check('a depressive pattern').allowed, isFalse);
    });

    test('diagnos stem catches diagnose/diagnostic inflections', () {
      expect(filter.check('we can diagnose this').allowed, isFalse);
      expect(filter.check('a diagnostic marker').allowed, isFalse);
    });

    test('treat stem catches treatment/treating inflections', () {
      expect(filter.check('begin treatment now').allowed, isFalse);
      expect(filter.check('treating the condition').allowed, isFalse);
    });

    test('screen stem catches screening', () {
      expect(filter.check('a screening tool').allowed, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // Word-boundary correctness — banned stems must NOT fire mid-word.
  // ---------------------------------------------------------------------------
  group('word-boundary aware: no false positives on innocent words', () {
    const innocent = <String>[
      // "treat" must not fire on "retreat".
      'A weekend retreat can help you feel more rested.',
      // unrelated wellness sentence.
      'Your bedtime has drifted later this week.',
      // bare "anxiety"/"anxious" is a plain emotion word, NOT a banned term.
      "You've felt anxious on a few low-sleep days.",
      'Reducing anxiety through rest can help you feel better.',
      // "rested" / "rest" must not trip anything.
      'Consistent rest supports how you feel.',
    ];

    for (final phrase in innocent) {
      test('allows innocent: "${_short(phrase)}"', () {
        expect(filter.check(phrase).allowed, isTrue,
            reason: 'False positive on: $phrase');
      });
    }

    test('"retreat" does not trip the "treat" stem', () {
      expect(filter.containsBanned('a quiet retreat'), isFalse);
    });

    test('bare "anxiety" alone is allowed; "anxiety disorder" is not', () {
      expect(filter.check('a little anxiety today').allowed, isTrue);
      expect(filter.check('an anxiety disorder').allowed, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // Named conditions beyond the spec stems (FDA review finding: stem list is a
  // floor, not the whole policy). Each MUST be rejected.
  // ---------------------------------------------------------------------------
  group('named disease/condition lexicon is rejected', () {
    const conditionPhrases = <String>[
      'this looks like sleep apnea',
      'your readings suggest hypertension',
      'this could be an arrhythmia',
      'signs of bipolar',
      'this may be PTSD',
      'consistent with ADHD',
      'this resembles dementia',
      'early diabetes indicators',
    ];
    for (final phrase in conditionPhrases) {
      test('rejects condition: "${_short(phrase)}"', () {
        final r = filter.check(phrase);
        expect(r.allowed, isFalse, reason: 'Condition name slipped through: $phrase');
        expect(r.sanitized, isEmpty, reason: 'Rejected text must not surface.');
      });
    }

    test('innocent words near condition lexicon do not false-positive', () {
      // "apnea"/"bipolar" etc. are distinctive; plain wellness text is clean.
      expect(filter.check('your steps rose and your sleep was steady').allowed,
          isTrue);
    });
  });


  group('SafetyResult contract', () {
    test('clean text returns allow with identical sanitized text', () {
      const text = 'Your steps were steady this week; movement supports mood.';
      final result = filter.check(text);
      expect(result, isA<SafetyResult>());
      expect(result.allowed, isTrue);
      expect(result.sanitized, text);
      expect(result.wasModified, isFalse);
    });

    test('rejected result carries specific banned terms in the reasons', () {
      final result =
          filter.check('this is clinical depression and needs treatment');
      expect(result.allowed, isFalse);
      // Three distinct stems present: clinical, depress, treat.
      expect(result.rejectedReasons.length, greaterThanOrEqualTo(3));
      final joined = result.rejectedReasons.join(' ').toLowerCase();
      expect(joined, contains('clinical'));
      expect(joined, contains('depress'));
      expect(joined, contains('treat'));
      expect(result.wasModified, isTrue);
    });

    test('rejected result empties sanitized so unsafe text can never surface',
        () {
      const bad = 'you may have depression';
      final result = filter.check(bad);
      // Defense-in-depth: on reject, sanitized is empty (not the echoed input),
      // so banned text cannot leak even if a caller forgets to check `allowed`.
      expect(result.allowed, isFalse);
      expect(result.sanitized, isEmpty);
    });

    test('findBanned reports the exact matched substring and stem', () {
      final hits = filter.findBanned('clearly a Diagnosis here');
      expect(hits, hasLength(1));
      expect(hits.single.stem, 'diagnos');
      expect(hits.single.match, 'Diagnosis'); // original casing preserved
    });

    test('findBanned de-duplicates by stem', () {
      final hits = filter.findBanned('treatment after treatment after treat');
      expect(hits.where((h) => h.stem == 'treat'), hasLength(1));
    });

    test('empty string is allowed', () {
      final result = filter.check('');
      expect(result.allowed, isTrue);
      expect(result.sanitized, '');
    });
  });

  // ---------------------------------------------------------------------------
  // The banned-stem list is exposed as a static const for the eval suite.
  // ---------------------------------------------------------------------------
  group('bannedStems static surface', () {
    test('is non-empty and contains the spec vocabulary', () {
      expect(SafetyFilter.bannedStems, isNotEmpty);
      for (final stem in <String>[
        'depress',
        'insomnia',
        'disorder',
        'clinical',
        'diagnos',
        'patholog',
        'abnormal',
        'symptom',
        'screen',
        'treat',
      ]) {
        expect(SafetyFilter.bannedStems, contains(stem),
            reason: 'Missing required banned stem: $stem');
      }
    });

    test('determinism: same input yields the same result twice', () {
      const text = 'These signs indicate clinical depression — start treatment.';
      expect(filter.check(text), filter.check(text));
    });
  });
}

/// Trims a phrase for a readable test description.
String _short(String s) => s.length <= 48 ? s : '${s.substring(0, 45)}...';
