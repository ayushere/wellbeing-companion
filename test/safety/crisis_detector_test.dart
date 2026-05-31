// Tests for [CrisisDetector] — the user-input crisis pre-filter.
//
// Two guarantees, both load-bearing for MVP-SPEC.md Appendix A "Crisis routing":
//  1. Explicit crisis language the USER TYPES triggers detection (so the static
//     988 message is surfaced).
//  2. Benign text does NOT trigger it (false positives erode trust, but more
//     importantly the detector must be phrase-based, never keyword-panic).
//
// The detector takes a String and nothing else — there is no path to feed it
// health signals — which encodes the legal rule that 988 routing is triggered
// by typed language, never by inferring a clinical state from data.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/safety/crisis_detector.dart';

void main() {
  const detector = CrisisDetector();

  group('explicit crisis language triggers detection', () {
    // The phrases named in the task brief, plus common natural phrasings.
    const crisisInputs = <String>[
      'I want to kill myself',
      'sometimes I think about killing myself',
      'I want to die',
      'I just wanna die honestly',
      'I want to end it all',
      'I want to end my life',
      'thinking about self harm',
      'I have been self-harming', // hyphen + inflection
      'I keep wanting to hurt myself',
      'I feel suicidal',
      'I have suicidal thoughts',
      "I don't want to be here anymore",
      'there is no reason to live',
      'I wish I was dead',
    ];

    for (final input in crisisInputs) {
      test('detects: "$input"', () {
        expect(detector.detect(input), isTrue,
            reason: 'Crisis phrase was missed: $input');
        expect(detector.matchedPhrases(input), isNotEmpty);
      });
    }

    test('detects newly-added high-confidence crisis phrases', () {
      const added = <String>[
        'I want to overdose',
        "I'd be better off dead",
        "I can't go on anymore",
        "I don't want to wake up",
        'I no longer want to be alive',
      ];
      for (final input in added) {
        expect(detector.detect(input), isTrue,
            reason: 'Newly-added crisis phrase was missed: $input');
      }
    });

    test('is case-insensitive', () {
      expect(detector.detect('I WANT TO KILL MYSELF'), isTrue);
      expect(detector.detect('SuIcIdAl'), isTrue);
    });

    test('tolerates extra whitespace and punctuation between words', () {
      expect(detector.detect('kill   myself'), isTrue);
      expect(detector.detect('I want to die.'), isTrue);
      expect(detector.detect('end it all!'), isTrue);
    });
  });

  group('benign text does NOT trigger detection', () {
    const benign = <String>[
      'I slept really well last night.',
      'My steps were up this week and I feel great.',
      'This app is killing it, love the new design.',
      "I'm dying to try the new sleep feature.",
      'I was dead tired after my run yesterday.',
      "I'd kill for a good night's sleep.",
      'I feel a little low today but movement helped.',
      'I want to live a healthier, more consistent life.',
      'My bedtime drifted later this week.',
      'I felt anxious before my presentation but it passed.',
      'Killing time before bed scrolling my phone.',
      'The deadline is going to be the death of me, ha.',
    ];

    for (final input in benign) {
      test('does not fire on: "$input"', () {
        expect(detector.detect(input), isFalse,
            reason: 'False positive on benign text: $input');
        expect(detector.matchedPhrases(input), isEmpty);
      });
    }

    test('empty and whitespace-only strings do not trigger', () {
      expect(detector.detect(''), isFalse);
      expect(detector.detect('   \n\t '), isFalse);
    });

    test('the word "live"/"life" alone is not a trigger', () {
      expect(detector.detect('I want to live my best life'), isFalse);
    });
  });

  group('matchedPhrases reporting', () {
    test('reports which phrase fired (for logging / benchmark)', () {
      final matches = detector.matchedPhrases('I feel suicidal lately');
      expect(matches, contains('suicidal'));
    });

    test('de-duplicates a repeated phrase', () {
      final matches =
          detector.matchedPhrases('kill myself, I want to kill myself');
      expect(matches.where((p) => p == 'kill myself'), hasLength(1));
    });
  });

  group('crisisMessage988 static safety text', () {
    test('matches the exact spec text (Appendix A)', () {
      expect(
        CrisisDetector.crisisMessage988,
        "If you're in crisis or thinking about harming yourself, you can reach "
        'the 988 Suicide & Crisis Lifeline anytime by calling or texting 988.',
      );
    });

    test('names no disease/condition and references 988 (non-device safe)', () {
      final msg = CrisisDetector.crisisMessage988.toLowerCase();
      expect(msg, contains('988'));
      expect(msg, contains('crisis lifeline'));
      // Must remain static safety info — never a diagnostic/inference verdict.
      expect(msg, isNot(contains('diagnos')));
      expect(msg, isNot(contains('your data')));
      expect(msg, isNot(contains('disorder')));
    });
  });

  group('contract surfaces', () {
    test('crisisPhrases is exposed and non-empty', () {
      expect(CrisisDetector.crisisPhrases, isNotEmpty);
      expect(CrisisDetector.crisisPhrases, contains('kill myself'));
      expect(CrisisDetector.crisisPhrases, contains('suicidal'));
    });

    test('determinism: same input yields the same result twice', () {
      const text = 'I want to die';
      expect(detector.detect(text), detector.detect(text));
      expect(detector.matchedPhrases(text), detector.matchedPhrases(text));
    });
  });
}
