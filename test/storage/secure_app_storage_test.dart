// Tests for the encrypted, platform-backed AppStorage implementation.
//
// We inject a mocktail mock of FlutterSecureStorage so no test ever touches the
// real Keychain/Keystore. The mock is backed by an in-memory map so reads see
// what prior writes stored, letting us assert true round-trips.
//
// Security-critical assertions:
//  * a cloud apiKey round-trips through the encrypted store, and
//  * the toString of a restored config never exposes that key.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/storage/secure_app_storage.dart';

class MockSecureStorage extends Mock implements FlutterSecureStorage {}

/// Wires a mocktail [MockSecureStorage] to an in-memory [backing] map so that
/// `read` returns whatever a prior `write` stored under the same key.
MockSecureStorage backedMock(Map<String, String> backing) {
  final mock = MockSecureStorage();

  when(() => mock.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      )).thenAnswer((invocation) async {
    final key = invocation.namedArguments[#key] as String;
    final value = invocation.namedArguments[#value] as String?;
    if (value == null) {
      backing.remove(key);
    } else {
      backing[key] = value;
    }
  });

  when(() => mock.read(key: any(named: 'key')))
      .thenAnswer((invocation) async {
    final key = invocation.namedArguments[#key] as String;
    return backing[key];
  });

  return mock;
}

void main() {
  group('SecureAppStorage — consent', () {
    test('defaults to false when nothing is stored', () async {
      final storage = SecureAppStorage(storage: backedMock({}));
      expect(await storage.hasConsented(), isFalse);
    });

    test('round-trips a consent decision through the secure store', () async {
      final backing = <String, String>{};
      final storage = SecureAppStorage(storage: backedMock(backing));

      await storage.setConsented(true);
      expect(await storage.hasConsented(), isTrue);

      await storage.setConsented(false);
      expect(await storage.hasConsented(), isFalse);
    });
  });

  group('SecureAppStorage — backend config', () {
    test('returns null when no config is stored', () async {
      final storage = SecureAppStorage(storage: backedMock({}));
      expect(await storage.readBackendConfig(), isNull);
    });

    test('round-trips an on-device config', () async {
      final backing = <String, String>{};
      final storage = SecureAppStorage(storage: backedMock(backing));
      const config = BackendConfig.onDevice(modelName: 'phi-3-mini');

      await storage.writeBackendConfig(config);

      expect(await storage.readBackendConfig(), config);
    });

    test('round-trips a cloud config and preserves its apiKey', () async {
      final backing = <String, String>{};
      final storage = SecureAppStorage(storage: backedMock(backing));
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

    test('toString of a stored config never exposes the apiKey', () async {
      final backing = <String, String>{};
      final storage = SecureAppStorage(storage: backedMock(backing));
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'sk-super-secret',
        modelName: 'gpt-4o-mini',
      );

      await storage.writeBackendConfig(config);
      final restored = await storage.readBackendConfig();

      expect(restored.toString(), isNot(contains('sk-super-secret')));
    });
  });

  group('SecureAppStorage — mood logs', () {
    test('returns an empty list when none are stored', () async {
      final storage = SecureAppStorage(storage: backedMock({}));
      expect(await storage.readMoodLogs(), isEmpty);
    });

    test('addMoodLog read-modify-writes the array preserving order', () async {
      final backing = <String, String>{};
      final storage = SecureAppStorage(storage: backedMock(backing));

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
  });
}
