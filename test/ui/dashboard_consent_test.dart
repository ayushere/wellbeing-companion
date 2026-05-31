// Verifies the PER-USE off-device consent gate on the dashboard: when the
// selected backend sends data off-device (a cloud config here), tapping
// 'Reflect on today' must first show a confirmation dialog, and tapping
// 'Cancel' must abort — no generation, no navigation.
//
// The gate is the load-bearing privacy/legal control (MVP-SPEC.md §3/§5, Apple
// 5.1.2, FTC Health Breach Rule): nothing leaves the device without an explicit
// per-use confirmation.
//
// Light wiring: insightServiceProvider is read ONLY inside generate(), which the
// Cancel path never reaches, so a recording fake backend lets us assert the
// model was never invoked without standing up a real backend.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/health/fake_health_repository.dart';
import 'package:wellbeing_companion/insight/insight_service.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/storage/in_memory_app_storage.dart';
import 'package:wellbeing_companion/ui/dashboard_screen.dart';
import 'package:wellbeing_companion/ui/insight_screen.dart';

/// A cloud-config notifier so [BackendConfig.sendsDataOffDevice] is true. Skips
/// the background hydrate by overriding build() (no super call).
class _CloudBackendConfigNotifier extends BackendConfigNotifier {
  @override
  BackendConfig build() => const BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'test-key',
        modelName: 'frontier-1',
      );
}

/// Records whether the model was ever asked to complete. On the Cancel path it
/// must stay at zero.
class _RecordingBackend implements LlmBackend {
  int callCount = 0;

  @override
  String get name => 'recording-test-backend';

  @override
  Future<String> complete(String systemPrompt, String userPrompt) async {
    callCount++;
    return 'should not be reached on the cancel path';
  }
}

void main() {
  testWidgets(
      'cloud backend: tapping Reflect shows the off-device consent dialog; '
      'Cancel aborts (no generation, no navigation)', (tester) async {
    final backend = _RecordingBackend();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStorageProvider.overrideWithValue(InMemoryAppStorage()),
          healthRepositoryProvider.overrideWithValue(FakeHealthRepository()),
          backendConfigProvider.overrideWith(_CloudBackendConfigNotifier.new),
          insightServiceProvider
              .overrideWithValue(InsightService(backend: backend)),
        ],
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Tap the reflect FAB.
    await tester.tap(find.text('Reflect on today'));
    await tester.pumpAndSettle();

    // The per-use consent dialog appears (endpoint-neutral wording).
    expect(find.text('Send data off your device?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Send and reflect'), findsOneWidget);

    // Cancel aborts.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Dialog gone, no generation happened, no navigation to the insight screen.
    expect(find.text('Send data off your device?'), findsNothing);
    expect(backend.callCount, 0);
    expect(find.byType(InsightScreen), findsNothing);
    expect(find.byType(DashboardScreen), findsOneWidget);
  });
}
