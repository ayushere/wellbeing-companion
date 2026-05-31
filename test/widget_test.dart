// Light widget smoke test for the wellbeing companion.
//
// Verifies the app builds and routes on consent. The safety gate itself is
// proven by the InsightService unit tests — these tests stay light: no device,
// no real model. Storage is overridden with an in-memory fake so consent state
// is fully controlled.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/main.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/storage/in_memory_app_storage.dart';
import 'package:wellbeing_companion/ui/dashboard_screen.dart';
import 'package:wellbeing_companion/ui/onboarding_screen.dart';

void main() {
  testWidgets('first run shows onboarding with the static legal disclaimer',
      (tester) async {
    final storage = InMemoryAppStorage();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStorageProvider.overrideWithValue(storage)],
        child: const WellbeingApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.byType(DashboardScreen), findsNothing);
    // The static legal disclaimer (verbatim, never filtered) is present.
    expect(find.textContaining('not a medical device'), findsWidgets);
    expect(find.text('I understand and agree'), findsOneWidget);
  });

  testWidgets('giving consent routes to the dashboard', (tester) async {
    final storage = InMemoryAppStorage();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStorageProvider.overrideWithValue(storage)],
        child: const WellbeingApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('I understand and agree'));
    await tester.tap(find.text('I understand and agree'));
    await tester.pumpAndSettle();

    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(OnboardingScreen), findsNothing);
    // Consent was persisted.
    expect(await storage.hasConsented(), isTrue);
  });

  testWidgets('with prior consent, launches straight to the dashboard',
      (tester) async {
    final storage = InMemoryAppStorage();
    await storage.setConsented(true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStorageProvider.overrideWithValue(storage)],
        child: const WellbeingApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(OnboardingScreen), findsNothing);
  });
}
