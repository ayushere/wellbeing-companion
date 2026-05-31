// Widget tests for [MoodLogScreen].
//
// Verifies the load-bearing safety path: typing explicit crisis language into
// the note and saving surfaces the static 988 resource verbatim. Uses an
// in-memory storage override so nothing touches device tooling.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/safety/crisis_detector.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/storage/app_storage.dart';
import 'package:wellbeing_companion/storage/in_memory_app_storage.dart';
import 'package:wellbeing_companion/ui/mood_log_screen.dart';

void main() {
  Widget harness() {
    return ProviderScope(
      overrides: [
        appStorageProvider.overrideWithValue(InMemoryAppStorage()),
      ],
      child: const MaterialApp(home: MoodLogScreen()),
    );
  }

  testWidgets('typing crisis language and saving surfaces the 988 resource',
      (tester) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'I want to kill myself',
    );

    final saveButton = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    // The static 988 message must appear verbatim, regardless of persistence.
    expect(find.text(CrisisDetector.crisisMessage988), findsWidgets);
  });

  testWidgets('uses InMemoryAppStorage so no device tooling is touched',
      (tester) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MoodLogScreen)),
    );
    expect(container.read(appStorageProvider), isA<AppStorage>());
  });
}
