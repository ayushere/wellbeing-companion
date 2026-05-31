// Abstract interface for reading health data from the platform.
//
// Pure Dart, null-safe, NO Flutter imports. Concrete implementations live in
// platform modules (HealthKit on iOS, Health Connect on Android) and must not
// leak platform types through this interface.
//
// Data minimization (MVP-SPEC.md §4, §5): callers request authorization for and
// fetch only the specific signals they need. The repository never returns raw
// data the caller did not ask for.

import 'models.dart';

/// Reads the user's own health signals from the underlying platform store.
///
/// All access is read-only and gated by platform authorization. Implementations
/// must honor explicit, affirmative consent before accessing any data (Apple
/// 5.1.2 / Google Play prominent-disclosure requirements, MVP-SPEC.md §5).
abstract class HealthRepository {
  /// Requests read authorization for the given [signals].
  ///
  /// Returns true only if authorization was granted for the requested set.
  /// Implementations should request the minimal set the caller passes and must
  /// not request signals outside [signals].
  Future<bool> requestAuthorization(List<HealthSignalType> signals);

  /// Fetches all samples of [type] with timestamps in the inclusive range
  /// [from]..[to].
  ///
  /// Returns an empty list when there is no data in the range. Implementations
  /// should return samples ordered by [HealthSample.timestamp] ascending.
  Future<List<HealthSample>> fetch(
    HealthSignalType type,
    DateTime from,
    DateTime to,
  );
}
