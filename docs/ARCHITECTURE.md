# Architecture

A layered, local-first design. The guiding principle: **the deterministic
metrics engine computes the numbers locally, and the LLM only ever *reflects*
on them.** The model never computes health math and never sees raw data it does
not need (data minimization).

```
┌──────────────────────────────────────────────────────────────┐
│ UI (lib/ui/)  onboarding · dashboard · insight · mood · settings│
├──────────────────────────────────────────────────────────────┤
│ STATE (lib/state/app_state.dart)  Riverpod 3 composition root  │
├──────────────────────────────────────────────────────────────┤
│ SAFETY LAYER (wraps every LLM call)                            │
│  • crisis pre-filter → 988 routing (lib/safety/crisis_detector)│
│  • wellness system prompt (lib/insight/system_prompt.dart)     │
│  • output post-filter (lib/safety/safety_filter.dart)          │
├──────────────────────────────────────────────────────────────┤
│ INSIGHT (lib/insight/insight_service.dart)                     │
│  the SINGLE path from data to displayed text                   │
│  + context_builder.dart (neutral, deterministic prompt)        │
├──────────────────────────────────────────────────────────────┤
│ LLM BACKEND ABSTRACTION (lib/llm/, lib/domain/llm_backend.dart)│
│  factory → on-device (Gemma) · self-hosted · cloud             │
├──────────────────────────────────────────────────────────────┤
│ METRICS ENGINE (lib/metrics/metrics_engine.dart) deterministic │
├──────────────────────────────────────────────────────────────┤
│ ENCRYPTED LOCAL STORE (lib/storage/) Keychain / Keystore       │
├──────────────────────────────────────────────────────────────┤
│ DATA INGESTION (lib/health/) HealthKit · Health Connect        │
└──────────────────────────────────────────────────────────────┘
```

## The single data → display path

`InsightService.generate()` (`lib/insight/insight_service.dart`) is the only
place an `LlmBackend` is called and the only path from health data to text shown
to the user. Flow:

1. If the optional user text contains crisis language (`CrisisDetector.detect`),
   short-circuit and surface the 988 message — **no LLM call**.
2. `buildUserPrompt(...)` assembles the user's own deterministic numbers into a
   neutral, fixed-order prompt (no interpretation).
3. The selected backend produces raw text.
4. `SafetyFilter.check()` gates it. If blocked, retry once with a stricter
   reminder; if blocked again, return a static safe fallback. Raw blocked text
   is never returned.

Because generation has exactly one chokepoint, the safety gate cannot be
bypassed by any screen. See [SAFETY.md](SAFETY.md).

## Domain contracts (`lib/domain/`)

Frozen, dependency-free interfaces the rest of the app builds against:
`models.dart` (HealthSample, DailyMetrics, Baseline, TrendDelta, MoodLog,
Insight), `backend_choice.dart` (BackendConfig + `isValid` / `sendsDataOffDevice`),
`health_repository.dart`, `llm_backend.dart`, `safety_guard.dart`.

## Backend abstraction (`lib/llm/`)

`BackendFactory.fromConfig()` dispatches a persisted `BackendConfig` to one of:

- `OnDeviceBackend` (+ `gemma_runtime.dart`) — Gemma via `flutter_gemma`
  (MediaPipe). Default. Nothing leaves the device.
- `SelfHostedBackend` — the user's own OpenAI-compatible endpoint.
- `CloudBackend` — a frontier API with the user's own key (**https-only**).

Self-hosted and cloud share `openai_compatible_backend.dart` and accept an
injected `http.Client` (so tests never touch the network).

## State (`lib/state/app_state.dart`)

Riverpod 3 (`Notifier`/`AsyncNotifier`). Providers wire storage (default
`SecureAppStorage` in `main.dart`), the health repository (default
`FakeHealthRepository`), backend config (with a hydrate race-guard), a shared
disposed `http.Client`, and the insight controller. The dashboard requests
authorization for exactly its four read signals before fetching (data
minimization).

## Device-unverified seams

Two files compile against the real plugin APIs and pass the iOS build but have
**not** run on hardware:

- `lib/llm/gemma_runtime.dart` — on-device model download + inference.
- `lib/health/health_repository_adapter.dart` — HealthKit / Health Connect reads.

Until validated on a device, the app defaults to `FakeHealthRepository` (seeded
synthetic data) and `InMemoryAppStorage` is available as a fallback, so the full
pipeline runs on a simulator or desktop target.
