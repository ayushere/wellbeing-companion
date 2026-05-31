// Riverpod 3.x state wiring for the wellbeing companion.
//
// This is the single composition root the UI consumes. It wires the FROZEN
// foundation contracts (AppStorage, HealthRepository, BackendFactory +
// InsightService, GemmaRuntime, the deterministic metrics engine) into
// providers the screens watch/read.
//
// Defaults are chosen so the app runs end-to-end with NO device tooling:
//  * storage  -> InMemoryAppStorage (volatile; SecureAppStorage swaps in when
//                Keychain/Keystore tooling lands — see comment below).
//  * health   -> FakeHealthRepository seeded with deterministic synthetic data
//                (DeviceHealthRepository swaps in when package:health native
//                setup lands — see comment below).
//  * backend  -> BackendConfig.onDevice(modelName: 'gemma') — the privacy hero.
//
// PRIVACY/LEGAL: only the user-selected backend ever performs network I/O, and
// only BackendChoice.cloud sends data off-device (gated by explicit consent in
// the Settings screen). Nothing here transmits health data anywhere.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/domain/models.dart';
import 'package:wellbeing_companion/health/fake_health_repository.dart';
import 'package:wellbeing_companion/domain/health_repository.dart';
import 'package:wellbeing_companion/insight/insight_service.dart';
import 'package:wellbeing_companion/llm/backend_factory.dart';
import 'package:wellbeing_companion/llm/gemma_runtime.dart';
import 'package:wellbeing_companion/metrics/metrics_engine.dart';
import 'package:wellbeing_companion/storage/app_storage.dart';
import 'package:wellbeing_companion/storage/in_memory_app_storage.dart';

// ---------------------------------------------------------------------------
// Foundation providers (overridable in tests via ProviderScope.overrides).
// ---------------------------------------------------------------------------

/// The local-first persistence layer.
///
/// Defaults to [InMemoryAppStorage] so the app runs with no device tooling.
/// When Keychain/Keystore tooling lands, override this with
/// `SecureAppStorage()` (encrypted at rest, FTC Health Breach Rule) — e.g. in
/// `main()` via `ProviderScope(overrides: [appStorageProvider.overrideWithValue(SecureAppStorage())])`.
final appStorageProvider = Provider<AppStorage>((ref) {
  return InMemoryAppStorage();
});

/// The health-data source.
///
/// Defaults to a deterministic, seeded [FakeHealthRepository] so the full
/// pipeline (metrics -> context -> LLM -> safety -> insight) runs without
/// HealthKit / Health Connect. Swap in `DeviceHealthRepository` (package:health
/// adapter) when native device tooling lands by overriding this provider.
final healthRepositoryProvider = Provider<HealthRepository>((ref) {
  return FakeHealthRepository(initialSamples: _seedSamples());
});

/// The on-device model runtime, used by the Settings screen to download a model.
///
/// Defaults to the real [FlutterGemmaRuntime]; tests override it with a fake so
/// no platform call is made.
final gemmaRuntimeProvider = Provider<GemmaRuntime>((ref) {
  return const FlutterGemmaRuntime();
});

// ---------------------------------------------------------------------------
// Consent gate (storage-backed, async).
// ---------------------------------------------------------------------------

/// Whether the user has given affirmative consent. The app must route to
/// onboarding until this is true, and must not touch health data before it.
///
/// Async because it reads persisted state on first build. The UI shows a brief
/// loading state while it resolves.
class ConsentNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final storage = ref.watch(appStorageProvider);
    return storage.hasConsented();
  }

  /// Persists [value] then updates state so routing reacts immediately.
  Future<void> setConsent(bool value) async {
    final storage = ref.read(appStorageProvider);
    await storage.setConsented(value);
    state = AsyncData(value);
  }
}

final consentProvider = AsyncNotifierProvider<ConsentNotifier, bool>(
  ConsentNotifier.new,
);

// ---------------------------------------------------------------------------
// Backend configuration (storage-backed, synchronous with background hydrate).
// ---------------------------------------------------------------------------

/// Holds the active [BackendConfig]. Defaults to the on-device hero backend and
/// hydrates from storage in the background so [insightServiceProvider] can stay
/// synchronous (no AsyncValue juggling at every call site).
class BackendConfigNotifier extends Notifier<BackendConfig> {
  bool _userSet = false;

  @override
  BackendConfig build() {
    // Kick off a background hydrate; until it completes the default is used.
    _hydrate();
    return const BackendConfig.onDevice(modelName: 'gemma');
  }

  Future<void> _hydrate() async {
    // Fire-and-forget: any failure decoding persisted config (corrupt bytes, a
    // schema migration that changed the shape, an enum value that no longer
    // exists) must NOT escape as an uncaught async error — there is no global
    // handler, so it would crash the zone. On ANY failure we keep the safe
    // on-device default; the user can re-pick a backend in Settings.
    try {
      final storage = ref.read(appStorageProvider);
      final stored = await storage.readBackendConfig();
      // Don't clobber an explicit user choice that landed before hydrate
      // finished (last-writer-wins guard, now that persistence is live).
      if (stored != null && !_userSet) state = stored;
    } catch (_) {
      // Keep the on-device default already set in build(). Intentionally
      // swallowed: a bad persisted value must never break startup.
    }
  }

  /// Persists [config] and updates state. The [BackendConfig.apiKey] is a
  /// secret: it is handed only to the storage layer (encrypted) and never
  /// logged here.
  Future<void> setConfig(BackendConfig config) async {
    _userSet = true;
    final storage = ref.read(appStorageProvider);
    await storage.writeBackendConfig(config);
    state = config;
  }
}

final backendConfigProvider =
    NotifierProvider<BackendConfigNotifier, BackendConfig>(
  BackendConfigNotifier.new,
);

/// A single shared [http.Client] for the off-device backends.
///
/// [insightServiceProvider] rebuilds on every backend-config change, and the
/// self-hosted/cloud backends each open their own connection pool. Owning one
/// client here and closing it on dispose avoids leaking a client (and its
/// sockets) on every switch. On-device ignores it.
final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// The [InsightService] built from the active backend, with the safety gate
/// (SafetyFilter + CrisisDetector + wellness system prompt) baked in by the
/// frozen [InsightService] defaults. Rebuilds when the backend config changes.
final insightServiceProvider = Provider<InsightService>((ref) {
  final config = ref.watch(backendConfigProvider);
  // Reuse the shared client so a config switch doesn't leak the previous
  // backend's http.Client (closed when httpClientProvider is disposed).
  final LlmBackend backend = BackendFactory.fromConfig(
    config,
    httpClient: ref.watch(httpClientProvider),
  );
  return InsightService(backend: backend);
});

// ---------------------------------------------------------------------------
// Mood logs (storage-backed, async).
// ---------------------------------------------------------------------------

/// The user's self-logged mood entries.
class MoodLogsNotifier extends AsyncNotifier<List<MoodLog>> {
  @override
  Future<List<MoodLog>> build() async {
    final storage = ref.watch(appStorageProvider);
    return storage.readMoodLogs();
  }

  /// Appends [log] (read-modify-write happens in the storage layer) and
  /// refreshes state.
  Future<void> add(MoodLog log) async {
    final storage = ref.read(appStorageProvider);
    await storage.addMoodLog(log);
    state = AsyncData(await storage.readMoodLogs());
  }
}

final moodLogsProvider =
    AsyncNotifierProvider<MoodLogsNotifier, List<MoodLog>>(
  MoodLogsNotifier.new,
);

// ---------------------------------------------------------------------------
// Dashboard data: deterministic metrics derived from the health repository.
// ---------------------------------------------------------------------------

/// Thrown by [dashboardDataProvider] when the platform did not grant read
/// authorization for the requested health signals.
///
/// A denied grant is an expected, non-error state (the user declined the OS
/// permission prompt), so the dashboard surfaces a calm "access not granted"
/// message rather than a raw exception dump. With the default
/// [FakeHealthRepository] authorization is granted, so this never fires in the
/// pre-tooling/test path.
class HealthAccessDeniedException implements Exception {
  const HealthAccessDeniedException();

  @override
  String toString() => 'HealthAccessDeniedException: health access not granted';
}

/// The bundle of already-computed, neutral numbers the dashboard shows and the
/// [InsightService] reflects on. Nothing here is interpreted — the metrics
/// engine produced these locally and deterministically.
class DashboardData {
  const DashboardData({
    required this.today,
    required this.baseline,
    required this.deltas,
  });

  final DailyMetrics today;
  final Baseline baseline;
  final List<TrendDelta> deltas;
}

/// Fetches the recent window from the health repository and reduces it to the
/// neutral [DashboardData] via the deterministic metrics engine.
///
/// Pure read path: this never sends data anywhere. The signals fetched are
/// exactly the ones the UI reflects on (data minimization).
final dashboardDataProvider = FutureProvider<DashboardData>((ref) async {
  final repo = ref.watch(healthRepositoryProvider);
  final now = DateTime.now();
  final from = now.subtract(const Duration(days: 30));

  // Affirmative, in-app consent must precede any health-data access (Apple
  // 5.1.2 / Google Play prominent-disclosure, MVP-SPEC.md §5). The real
  // DeviceHealthRepository.fetch throws StateError until this succeeds; the
  // FakeHealthRepository default makes it a no-op that returns true, so tests
  // stay green. Request EXACTLY the four signals this provider reads below and
  // no others (data minimization, MVP-SPEC.md §4/§5).
  final granted = await repo.requestAuthorization(const [
    HealthSignalType.sleepDuration,
    HealthSignalType.steps,
    HealthSignalType.hrv,
    HealthSignalType.restingHeartRate,
  ]);

  // A denied grant is a calm, expected state (the user declined the OS prompt),
  // not a transport failure. Surface it as a typed exception so the dashboard
  // renders a non-alarming "access not granted" message instead of a raw $e.
  // Fetching anyway would make every fetch below throw with a cryptic error.
  if (!granted) {
    throw const HealthAccessDeniedException();
  }

  // Fetch only the signals we reflect on (data minimization).
  final sleep = await repo.fetch(HealthSignalType.sleepDuration, from, now);
  final steps = await repo.fetch(HealthSignalType.steps, from, now);
  final hrv = await repo.fetch(HealthSignalType.hrv, from, now);
  final rhr = await repo.fetch(HealthSignalType.restingHeartRate, from, now);

  final all = <HealthSample>[...sleep, ...steps, ...hrv, ...rhr];

  final daily = computeDailyMetrics(all);
  final today = daily.isNotEmpty
      ? daily.last
      : DailyMetrics(date: DateTime(now.year, now.month, now.day));

  // A neutral rolling baseline for steps (a Tier-1 signal) over the window.
  final stepsBaseline = rollingBaseline(
        all,
        14,
        signal: HealthSignalType.steps,
      ) ??
      Baseline(
        signal: HealthSignalType.steps,
        mean: (today.stepCount ?? 0).toDouble(),
        standardDeviation: 0,
        sampleCount: daily.length,
        windowDays: 14,
        computedAt: now,
      );

  // Neutral recent trend for steps: today's value vs the rolling baseline.
  final deltas = <TrendDelta>[];
  if (today.stepCount != null) {
    final d = trendDelta(stepsBaseline, today.stepCount!.toDouble());
    if (d != null) deltas.add(d);
  }

  return DashboardData(
    today: today,
    baseline: stepsBaseline,
    deltas: deltas,
  );
});

// ---------------------------------------------------------------------------
// Insight generation controller.
// ---------------------------------------------------------------------------

/// Drives reflection generation. Holds the most recent [InsightOutcome] (or
/// null before the first run). The safety gate lives inside [InsightService] —
/// this controller only orchestrates inputs and surfaces the outcome.
class InsightController extends AsyncNotifier<InsightOutcome?> {
  @override
  Future<InsightOutcome?> build() async => null;

  /// Generates a reflection from current dashboard data + recent moods. An
  /// optional [userText] is crisis-checked first inside the service (no LLM
  /// call on that path).
  Future<void> generate({String? userText}) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final service = ref.read(insightServiceProvider);
      final data = await ref.read(dashboardDataProvider.future);
      final moods = await ref.read(moodLogsProvider.future);
      return service.generate(
        today: data.today,
        baseline: data.baseline,
        deltas: data.deltas,
        recentMoods: moods,
        userText: userText,
      );
    });
  }
}

final insightControllerProvider =
    AsyncNotifierProvider<InsightController, InsightOutcome?>(
  InsightController.new,
);

// ---------------------------------------------------------------------------
// Deterministic seed data for the FakeHealthRepository (pre-tooling dev).
// ---------------------------------------------------------------------------

/// Builds a small, deterministic set of synthetic samples so the app shows
/// real-looking neutral data before device tooling lands. Values are arbitrary
/// and carry no clinical meaning.
List<HealthSample> _seedSamples() {
  final now = DateTime.now();
  DateTime day(int agoDays) => DateTime(now.year, now.month, now.day - agoDays);

  final samples = <HealthSample>[];
  // 14 days of steps, sleep onset, hrv and resting HR with mild variation.
  const steps = <int>[
    8200, 7400, 9100, 6800, 10200, 5600, 8800, //
    7900, 9300, 6400, 8100, 7700, 8600, 9000,
  ];
  for (var i = 0; i < steps.length; i++) {
    final d = day(steps.length - 1 - i);
    samples.add(HealthSample(
      type: HealthSignalType.steps,
      value: steps[i].toDouble(),
      timestamp: d.add(const Duration(hours: 20)),
    ));
    // Sleep onset around 23:00 +/- a little, expressed via the onset timestamp.
    final onsetMinute = 23 * 60 + ((i % 5) - 2) * 12; // ~22:36..23:24
    samples.add(HealthSample(
      type: HealthSignalType.sleepDuration,
      value: 7.5 * 60, // 7.5h in minutes (duration; onset timing drives stats)
      timestamp: d.add(Duration(minutes: onsetMinute)),
    ));
    samples.add(HealthSample(
      type: HealthSignalType.hrv,
      value: 55 + (i % 4) * 3.0,
      timestamp: d.add(const Duration(hours: 7)),
    ));
    samples.add(HealthSample(
      type: HealthSignalType.restingHeartRate,
      value: 60 + (i % 3) * 2.0,
      timestamp: d.add(const Duration(hours: 7)),
    ));
  }
  return samples;
}
