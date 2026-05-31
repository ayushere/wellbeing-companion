// Tests for the in-memory AppStorage used as the app's default store until
// device tooling lands, and as a lightweight fake in other tests.
//
// Covers round-trips for consent, BackendConfig (including a cloud config that
// carries an apiKey), and mood logs.

import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/storage/in_memory_app_storage.dart';

void main() {
  group('InMemoryAppStorage — consent', () {
    test('defaults to false before anything is written', () async {
      final storage = InMemoryAppStorage();
      expect(await storage.hasConsented(), isFalse);
    });

    test('round-trips a true/false decision', () async {
      final storage = InMemoryAppStorage();
      await storage.setConsented(true);
      expect(await storage.hasConsented(), isTrue);
      await storage.setConsented(false);
      expect(await storage.hasConsented(), isFalse);
    });
  });

  group('InMemoryAppStorage — backend config', () {
    test('returns null when nothing is stored', () async {
      final storage = InMemoryAppStorage();
      expect(await storage.readBackendConfig(), isNull);
    });

    test('round-trips an on-device config', () async {
      final storage = InMemoryAppStorage();
      const config = BackendConfig.onDevice(modelName: 'phi-3-mini');
      await storage.writeBackendConfig(config);
      expect(await storage.readBackendConfig(), config);
    });

    test('round-trips a cloud config including its apiKey', () async {
      final storage = InMemoryAppStorage();
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'sk-user-secret',
        modelName: 'gpt-4o-mini',
      );
      await storage.writeBackendConfig(config);

      final restored = await storage.readBackendConfig();
      expect(restored, config);
      expect(restored!.apiKey, 'sk-user-secret');
    });

    test('overwrites a previously stored config', () async {
      final storage = InMemoryAppStorage();
      await storage.writeBackendConfig(
        const BackendConfig.onDevice(modelName: 'phi-3-mini'),
      );
      const updated = BackendConfig(
        choice: BackendChoice.selfHosted,
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
      );
      await storage.writeBackendConfig(updated);
      expect(await storage.readBackendConfig(), updated);
    });
  });

  group('InMemoryAppStorage — mood logs', () {
    test('returns an empty list before anything is logged', () async {
      final storage = InMemoryAppStorage();
      expect(await storage.readMoodLogs(), isEmpty);
    });

    test('appends logs and preserves insertion order', () async {
      final storage = InMemoryAppStorage();
      final first = MoodLog(
        timestamp: DateTime.utc(2026, 1, 1, 8),
        score: 4,
        note: 'rested',
      );
      final second = MoodLog(
        timestamp: DateTime.utc(2026, 1, 2, 9, 30),
        score: 2,
      );

      await storage.addMoodLog(first);
      await storage.addMoodLog(second);

      final logs = await storage.readMoodLogs();
      expect(logs, hasLength(2));
      expect(logs[0], first);
      expect(logs[1], second);
      expect(logs[1].note, isNull);
    });

    test('readMoodLogs returns a copy that cannot mutate the store', () async {
      final storage = InMemoryAppStorage();
      await storage.addMoodLog(
        MoodLog(timestamp: DateTime.utc(2026, 1, 1), score: 3),
      );

      final logs = await storage.readMoodLogs();
      logs.clear();

      expect(await storage.readMoodLogs(), hasLength(1));
    });
  });
}
