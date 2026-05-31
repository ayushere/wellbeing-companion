// Encrypted, platform-backed AppStorage implementation.
//
// Backed by flutter_secure_storage: Keychain on iOS/macOS, Keystore-wrapped
// EncryptedSharedPreferences on Android. All values are therefore ENCRYPTED AT
// REST, satisfying the FTC Health Breach Rule local-first requirement
// (MVP-SPEC.md §5). This layer performs NO network I/O — data only ever moves
// between the app and the device's secure store.
//
// Serialization lives entirely here (the domain models are frozen contracts and
// carry no toJson/fromJson). The serializers are small and private.
//
// SECURITY: BackendConfig.apiKey is a secret. It is persisted (encrypted) but is
// never logged and never placed anywhere other than the secure store.

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/storage/app_storage.dart';

/// Secure-store keys. Kept private so the storage schema stays internal.
const String _kConsentedKey = 'consented';
const String _kBackendConfigKey = 'backend_config';
const String _kMoodLogsKey = 'mood_logs';

/// An [AppStorage] that persists to the device's encrypted secure store.
class SecureAppStorage implements AppStorage {
  /// Creates a store over [storage]. Inject a fake/mock in tests; in production
  /// it defaults to a real [FlutterSecureStorage] (Keychain / Keystore).
  SecureAppStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<bool> hasConsented() async {
    final raw = await _storage.read(key: _kConsentedKey);
    return raw == 'true';
  }

  @override
  Future<void> setConsented(bool value) async {
    await _storage.write(key: _kConsentedKey, value: value.toString());
  }

  @override
  Future<BackendConfig?> readBackendConfig() async {
    final raw = await _storage.read(key: _kBackendConfigKey);
    if (raw == null || raw.isEmpty) return null;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return _backendConfigFromJson(map);
  }

  @override
  Future<void> writeBackendConfig(BackendConfig config) async {
    final raw = jsonEncode(_backendConfigToJson(config));
    await _storage.write(key: _kBackendConfigKey, value: raw);
  }

  @override
  Future<List<MoodLog>> readMoodLogs() async {
    return _readMoodLogs();
  }

  @override
  Future<void> addMoodLog(MoodLog log) async {
    // Read-modify-write the stored array.
    final logs = await _readMoodLogs();
    logs.add(log);
    final raw = jsonEncode(logs.map(_moodLogToJson).toList());
    await _storage.write(key: _kMoodLogsKey, value: raw);
  }

  /// Reads and decodes the stored mood-log array, or an empty list when none.
  Future<List<MoodLog>> _readMoodLogs() async {
    final raw = await _storage.read(key: _kMoodLogsKey);
    if (raw == null || raw.isEmpty) return <MoodLog>[];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => _moodLogFromJson(e as Map<String, dynamic>))
        .toList();
  }

  // --- Private (de)serializers -----------------------------------------------
  // Kept here so the frozen domain models stay free of persistence concerns.

  Map<String, dynamic> _backendConfigToJson(BackendConfig config) =>
      <String, dynamic>{
        'choice': config.choice.name,
        'endpointUrl': config.endpointUrl,
        'apiKey': config.apiKey,
        'modelName': config.modelName,
      };

  BackendConfig _backendConfigFromJson(Map<String, dynamic> json) =>
      BackendConfig(
        choice: BackendChoice.values.byName(json['choice'] as String),
        endpointUrl: json['endpointUrl'] as String?,
        apiKey: json['apiKey'] as String?,
        modelName: json['modelName'] as String,
      );

  Map<String, dynamic> _moodLogToJson(MoodLog log) => <String, dynamic>{
        'timestamp': log.timestamp.toIso8601String(),
        'score': log.score,
        'note': log.note,
      };

  MoodLog _moodLogFromJson(Map<String, dynamic> json) => MoodLog(
        timestamp: DateTime.parse(json['timestamp'] as String),
        score: json['score'] as int,
        note: json['note'] as String?,
      );
}
