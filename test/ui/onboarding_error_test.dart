// Error-resilience tests for the consent entry path.
//
// On a real device the secure store (Keychain/Keystore) can throw a
// PlatformException when persisting consent. These tests prove the onboarding
// screen stays usable after such a failure: the button re-enables (the user is
// never stuck behind a permanent spinner) and a friendly, non-leaking message
// is shown so they can retry. Storage is faked so the failure is deterministic
// and no device tooling is needed.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/main.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/storage/app_storage.dart';

/// A fake store whose [setConsented] always throws, simulating a Keychain /
/// Keystore write failure. [hasConsented] returns false so the app routes to
/// onboarding (the screen under test). The remaining methods are unused here.
class _ThrowingOnWriteStorage implements AppStorage {
  @override
  Future<bool> hasConsented() async => false;

  @override
  Future<void> setConsented(bool value) async {
    throw Exception('keychain unavailable');
  }

  @override
  Future<BackendConfig?> readBackendConfig() async => null;

  @override
  Future<void> writeBackendConfig(BackendConfig config) async {}

  @override
  Future<List<MoodLog>> readMoodLogs() async => const <MoodLog>[];

  @override
  Future<void> addMoodLog(MoodLog log) async {}
}

void main() {
  testWidgets(
      'consent write failure re-enables the button and shows a retry message',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStorageProvider.overrideWithValue(_ThrowingOnWriteStorage()),
        ],
        child: const WellbeingApp(),
      ),
    );
    await tester.pumpAndSettle();

    final consentButton = find.text('I understand and agree');
    expect(consentButton, findsOneWidget);

    await tester.ensureVisible(consentButton);
    await tester.tap(consentButton);
    await tester.pumpAndSettle();

    // The user is not stuck: the label is back (no permanent spinner) and the
    // button is enabled again.
    expect(find.text('I understand and agree'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNotNull);

    // A friendly, non-leaking message is shown so the user can retry. The raw
    // exception string must never reach the UI.
    expect(
      find.text('Could not save your choice. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('keychain unavailable'), findsNothing);
  });
}
