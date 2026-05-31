// Local-first persistence interface for the wellbeing companion.
//
// Pure Dart, null-safe, NO Flutter imports. The concrete encrypted
// implementation (SecureAppStorage) lives alongside this and is the only place
// that touches a platform-backed keystore; this interface keeps the rest of the
// app decoupled from storage details and trivially fakeable in tests.
//
// All persisted data stays on the device (MVP-SPEC.md §5, FTC Health Breach
// Rule local-first requirement). Nothing in this layer performs network I/O.

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/models.dart';

/// Encrypted-at-rest local store for the small amount of state the app must
/// remember between launches: the user's consent decision, their selected LLM
/// backend configuration, and their self-logged mood entries.
///
/// Implementations must never transmit any of this off the device. The
/// [BackendConfig.apiKey] is a secret: it may be persisted (encrypted) but must
/// never be logged or surfaced anywhere else.
abstract class AppStorage {
  /// Whether the user has granted consent. Defaults to `false` when nothing has
  /// been stored yet.
  Future<bool> hasConsented();

  /// Persists the user's [value] consent decision.
  Future<void> setConsented(bool value);

  /// Reads the persisted backend configuration, or `null` if none is stored.
  Future<BackendConfig?> readBackendConfig();

  /// Persists [config] as the active backend configuration. The
  /// [BackendConfig.apiKey] is stored encrypted and is never logged.
  Future<void> writeBackendConfig(BackendConfig config);

  /// Reads all self-logged mood entries. Returns an empty list when none exist.
  Future<List<MoodLog>> readMoodLogs();

  /// Appends a single [log] to the stored mood entries (read-modify-write).
  Future<void> addMoodLog(MoodLog log);
}
