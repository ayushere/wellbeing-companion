// In-memory AppStorage implementation.
//
// Pure Dart, null-safe, NO Flutter imports. This is the app's default store
// until device tooling lands, and a convenient fake for tests. Nothing is
// persisted across process restarts and nothing leaves the device — the data
// lives only in the maps below.

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/storage/app_storage.dart';

/// A volatile, in-process [AppStorage]. State is held in plain fields and is
/// discarded when the instance is garbage-collected (or the app exits).
class InMemoryAppStorage implements AppStorage {
  bool _consented = false;
  BackendConfig? _config;
  final List<MoodLog> _moodLogs = <MoodLog>[];

  @override
  Future<bool> hasConsented() async => _consented;

  @override
  Future<void> setConsented(bool value) async {
    _consented = value;
  }

  @override
  Future<BackendConfig?> readBackendConfig() async => _config;

  @override
  Future<void> writeBackendConfig(BackendConfig config) async {
    _config = config;
  }

  @override
  Future<List<MoodLog>> readMoodLogs() async => List<MoodLog>.of(_moodLogs);

  @override
  Future<void> addMoodLog(MoodLog log) async {
    _moodLogs.add(log);
  }
}
