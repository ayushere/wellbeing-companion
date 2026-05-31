// Real platform adapter for [HealthRepository] — iOS (HealthKit) and Android
// (Health Connect), backed by `package:health` 13.3.1.
//
// DEVICE VALIDATION PENDING: the platform reads route through a `MethodChannel`
// and cannot be exercised in this environment (no Xcode / Android Studio). The
// pure signal->type mapping and the consent precondition ARE unit-tested
// (test/health/health_repository_adapter_test.dart); the fetch/ordering/range
// contract is pinned as an executable spec in fake_health_repository_test.dart.
//
// =============================================================================
// CONSENT IS A HARD PRECONDITION, NOT A NICETY (MVP-SPEC.md §5).
// =============================================================================
// This adapter must NEVER touch platform health data before the user has given
// explicit, affirmative, in-app consent. The spec requirements it enforces:
//
//  * Data minimization (§4, §5): request authorization for and fetch ONLY the
//    specific [HealthSignalType]s the caller passes. [platformTypesFor] maps
//    each readable signal to the minimal platform data type(s) — never a
//    broader set "just in case." Derived signals ([HealthSignalType.sleepRegularity],
//    [HealthSignalType.circadianTiming]) are computed locally by the metrics
//    engine and are NOT platform read types; the self-logged
//    [HealthSignalType.mood] is NEVER read from the platform store. Asking for
//    any of these throws [ArgumentError] (fail loud).
//
//  * In-app consent BEFORE access (§5, Google Play prominent-disclosure gate):
//    affirmative consent must be obtained via an in-app disclosure screen
//    *before* the first call into the platform store — it cannot live only in a
//    privacy policy. The consent UI is the caller's responsibility; this
//    adapter refuses to read ([fetch] throws [StateError]) until
//    [requestAuthorization] has succeeded for the requested signal.
//
//  * Apple 5.1.2 / HealthKit (§5): read-only access, gated by HealthKit
//    authorization. We request only [HealthDataAccess.READ] and never WRITE. On
//    iOS, HealthKit will not disclose whether READ was granted (privacy): a
//    "not determined" / denied read is indistinguishable from "no data", so a
//    granted [requestAuthorization] only means the prompt was shown without
//    error. Callers should surface an empty result honestly rather than implying
//    the user has no data.
//
//  * Local-first (§5, FTC Health Breach Rule): samples read here stay on the
//    device. This adapter performs NO network I/O. The only off-device path in
//    the whole app is the opt-in cloud LLM backend, gated separately.

import 'dart:io' show Platform;

import 'package:health/health.dart';
import 'package:wellbeing_companion/domain/health_repository.dart';
import 'package:wellbeing_companion/domain/models.dart';

/// Real, platform-backed [HealthRepository] for iOS (HealthKit) and Android
/// (Health Connect).
///
/// Read-only and consent-gated: [fetch] refuses to read a signal until
/// [requestAuthorization] has granted it. Platform types from `package:health`
/// never leak past this class — the [HealthRepository] interface stays
/// platform-agnostic.
class DeviceHealthRepository implements HealthRepository {
  /// Constructs the adapter.
  ///
  /// [health] injects the `package:health` client (defaults to a lazily-created
  /// `Health()` so unit tests that only exercise the pure paths never spin up a
  /// platform channel). [isIOSOverride] forces the platform branch for the
  /// HRV mapping in tests; in production it falls back to [Platform.isIOS].
  DeviceHealthRepository({Health? health, this._isIOSOverride})
      : _injectedHealth = health;

  final Health? _injectedHealth;
  Health? _lazyHealth;

  /// The `package:health` client, created on first real use so construction
  /// stays side-effect free (no platform channel touched until needed).
  Health get _health => _injectedHealth ?? (_lazyHealth ??= Health());

  final bool? _isIOSOverride;

  /// Whether to use the iOS (HealthKit) type set. Overridable for tests.
  bool get _isIOS => _isIOSOverride ?? Platform.isIOS;

  /// Signals the OS authorization prompt has been shown for without error.
  ///
  /// On iOS this does NOT guarantee READ was granted (HealthKit hides that for
  /// privacy); it is the precondition we can honestly enforce before reading.
  final Set<HealthSignalType> _authorizedSignals = <HealthSignalType>{};

  /// Maps a readable [signal] to the minimal set of platform [HealthDataType]s
  /// needed for it (data minimization, MVP-SPEC.md §4/§5).
  ///
  /// Platform split: heart-rate variability is exposed as
  /// [HealthDataType.HEART_RATE_VARIABILITY_SDNN] on iOS HealthKit and
  /// [HealthDataType.HEART_RATE_VARIABILITY_RMSSD] on Android Health Connect
  /// (confirmed against `package:health` 13.3.1's `dataTypeKeysIOS` /
  /// `dataTypeKeysAndroid`). [isIOS] selects the branch.
  ///
  /// Throws [ArgumentError] for signals that must never be read from the
  /// platform store:
  ///  * [HealthSignalType.sleepRegularity] / [HealthSignalType.circadianTiming]
  ///    are DERIVED locally by the metrics engine from sleep samples.
  ///  * [HealthSignalType.mood] is self-logged in-app.
  ///
  /// This is a pure function (no platform calls) so it is fully unit-testable.
  static List<HealthDataType> platformTypesFor(
    HealthSignalType signal, {
    required bool isIOS,
  }) {
    switch (signal) {
      case HealthSignalType.steps:
        return const [HealthDataType.STEPS];
      case HealthSignalType.restingHeartRate:
        return const [HealthDataType.RESTING_HEART_RATE];
      case HealthSignalType.sleepDuration:
        return const [HealthDataType.SLEEP_ASLEEP];
      case HealthSignalType.hrv:
        return isIOS
            ? const [HealthDataType.HEART_RATE_VARIABILITY_SDNN]
            : const [HealthDataType.HEART_RATE_VARIABILITY_RMSSD];
      case HealthSignalType.sleepRegularity:
      case HealthSignalType.circadianTiming:
        throw ArgumentError.value(
          signal,
          'signal',
          'is derived locally by the metrics engine — not a platform read type',
        );
      case HealthSignalType.mood:
        throw ArgumentError.value(
          signal,
          'signal',
          'is self-logged in-app — never read from the platform store',
        );
    }
  }

  @override
  Future<bool> requestAuthorization(List<HealthSignalType> signals) async {
    // Map every requested signal to its minimal platform read type(s). Passing
    // a derived/self-logged signal is a misuse and throws ArgumentError via
    // [platformTypesFor] — we never ask the platform for something we don't
    // read from it (data minimization).
    final types = <HealthDataType>[];
    for (final signal in signals) {
      types.addAll(platformTypesFor(signal, isIOS: _isIOS));
    }
    if (types.isEmpty) return false;

    // Deduplicate while preserving order; request READ only (never WRITE).
    final minimalTypes = types.toSet().toList();
    final permissions = List<HealthDataAccess>.filled(
      minimalTypes.length,
      HealthDataAccess.READ,
    );

    final granted = await _health.requestAuthorization(
      minimalTypes,
      permissions: permissions,
    );
    if (granted) {
      _authorizedSignals.addAll(signals);
    }
    return granted;
  }

  @override
  Future<List<HealthSample>> fetch(
    HealthSignalType type,
    DateTime from,
    DateTime to,
  ) async {
    // 1. Derived/self-logged signals are NEVER platform reads. Resolve the
    //    mapping FIRST so that asking for one fails as an ArgumentError before
    //    any auth check or channel call — it can never masquerade as a read.
    final platformTypes = platformTypesFor(type, isIOS: _isIOS);

    // 2. Consent precondition (MVP-SPEC.md §5): refuse to read until
    //    authorization for this signal has been granted.
    if (!_authorizedSignals.contains(type)) {
      throw StateError(
        'Cannot fetch $type before authorization is granted. Call '
        'requestAuthorization([$type]) after in-app consent (MVP-SPEC.md §5).',
      );
    }

    // 3. Read the minimal type(s) for this signal over the inclusive range.
    //    NO network I/O — this is a local platform-store read only.
    final points = await _health.getHealthDataFromTypes(
      types: platformTypes,
      startTime: from,
      endTime: to,
    );

    // 4. Convert each platform point to a domain sample. Keep only points of the
    //    requested signal's type(s) and only numeric values; drop the rest
    //    (data minimization). Honor the inclusive [from]..[to] contract on the
    //    sample timestamp regardless of native range semantics.
    final samples = <HealthSample>[];
    for (final point in points) {
      if (!platformTypes.contains(point.type)) continue;
      final value = point.value;
      if (value is! NumericHealthValue) continue;
      final ts = point.dateFrom;
      if (ts.isBefore(from) || ts.isAfter(to)) continue;
      samples.add(
        HealthSample(
          type: type,
          value: value.numericValue.toDouble(),
          timestamp: ts,
        ),
      );
    }

    // 5. Sort ascending by timestamp; empty list when there is no data.
    samples.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return samples;
  }
}
