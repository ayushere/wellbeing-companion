# PROGRESS — Wellbeing Companion (build handoff)

Last updated: 2026-05-31. Read alongside:
- `MVP-SPEC.md` (repo root) — authoritative design: concept, signal tiers, architecture §4, compliance §5, approved-phrasing library Appendix A.
- Auto-memory `MEMORY.md` — user profile, working style, project context.

This file = current BUILD STATE. The spec is the source of truth for *what to build*; this tracks *how far we've built it*.

---

## 1. What we're building
Open-source, local-first, whole-person wellbeing companion (Flutter). Reads the user's own Apple HealthKit / Google Health Connect data, uses an LLM for **reflective, non-diagnostic** insight. User chooses the backend: on-device Gemma (default/hero) / self-hosted / cloud (own key). Legal status = **non-device general-wellness product** ONLY because disciplined phrasing never names a disease, never calls data abnormal/diagnostic, never recommends treatment. The safety layer enforces this in code.

Solo indie dev. Digital-health attorney review + LLC are required pre-launch (external, not code).

---

## 2. STATUS (2026-05-31): software slice COMPLETE + verified
- **238 tests pass**, `flutter analyze` clean (No issues found).
- **iOS release build green**: `flutter build ios --no-codesign` → `✓ Built Runner.app (46.3MB)`. Real flutter_gemma (MediaPipe GenAI) + health (HealthKit) pods compiled.
- All 8 HIGH production-audit findings fixed + re-verified (see §5).
- Compliance-phrasing audit: clean (no banned disease/diagnostic terms in any user-facing string).

---

## 3. Environment / toolchain
- **Flutter 3.44.x** via Homebrew. PATH gotcha: every Bash call needs `export PATH="/opt/homebrew/bin:$PATH"` first.
- **Xcode 26.5** installed (full). **CocoaPods 1.16.2** installed. `pod install` works (~56s).
- Project: `/Users/d3vl0pr/newProject`, package `wellbeing_companion`, org `com.wellbeingcompanion`.
- Harmless warning on every flutter cmd: plugins "do not support Swift Package Manager" (they use CocoaPods). Ignore.
- iOS native config DONE + compile-verified: Podfile `platform :ios, '16.0'` + `use_frameworks! :linkage => :static`; pbxproj `IPHONEOS_DEPLOYMENT_TARGET = 16.0` (×3); HealthKit entitlement (`ios/Runner/Runner.entitlements` + `CODE_SIGN_ENTITLEMENTS` wired into 3 build configs); `NSHealthShareUsageDescription` in Info.plist (read-only, no medical wording). No `NSHealthUpdateUsageDescription` — app is read-only.

Commands:
```
export PATH="/opt/homebrew/bin:$PATH"; cd /Users/d3vl0pr/newProject
flutter pub get
flutter analyze                  # No issues found
flutter test                     # 238 passing
flutter build ios --no-codesign  # green (unsigned)
```

---

## 4. What's built (lib/)
- `domain/` — frozen contracts: models, backend_choice (BackendConfig: cloud now requires **https**; `sendsDataOffDevice` true for cloud OR remote self-hosted), health_repository, llm_backend, safety_guard.
- `safety/` — safety_filter (FDA output post-filter, `allBannedTerms`), crisis_detector (988 routing on user-typed text only).
- `metrics/metrics_engine.dart` — deterministic local math. LLM never computes; only reflects.
- `llm/` — backend_factory, on_device_backend + gemma_runtime (flutter_gemma 0.13.6; **DEVICE-UNVERIFIED**), self_hosted_backend, cloud_backend, openai_compatible_backend.
- `insight/insight_service.dart` — **THE only path from data to displayed text**: crisis-first → buildUserPrompt → backend.complete → SafetyFilter.check → retry-once-stricter → static `safeFallbackInsight`. Plus system_prompt, context_builder.
- `health/` — fake_health_repository (default data source, runs with no device), health_repository_adapter (DeviceHealthRepository, package:health; **DEVICE-UNVERIFIED**).
- `storage/` — app_storage, secure_app_storage (flutter_secure_storage, encrypted at rest; wired as the default in main.dart), in_memory_app_storage (test/fallback).
- `state/app_state.dart` — Riverpod 3 composition root (consent gate, backend config + hydrate guard, shared http client, insight controller, dashboard data w/ requestAuthorization-before-fetch).
- `ui/` — onboarding (consent + static disclaimer), dashboard (metrics, trends, per-use cloud-consent gate, optional "ask" field → crisis pre-filter, always-on 988 banner), insight (text + transparency driver chips), mood_log (accessible faces + prominent crisis dialog), settings (backend chooser + https enforcement + About/legal disclaimer), widgets.
- `main.dart` — ProviderScope wires SecureAppStorage; routes consent → onboarding/dashboard; recoverable consent-error screen.

---

## 5. Audit findings fixed (production hardening) — all 8 HIGH, verified
1. Mood-logger screen-reader accessibility (Semantics button/selected/labels, ExcludeSemantics emoji, liveRegion + sendAnnouncement, 48px targets, Wrap for text-scale).
2/3. Consent-failure resilience: onboarding try/catch/finally + SnackBar; main.dart recoverable `_ConsentError` w/ retry (no raw exception leaked).
4. BackendConfig `_hydrate` crash-guard: corrupt/migrated JSON → safe on-device default, never an uncaught async error.
5. Transport security: cloud blocks cleartext `http://` (in `BackendConfig.isValid` + the settings form); remote self-hosted now triggers the off-device disclosure (was cloud-only).
7. On-device not-installed → friendly SnackBar + "Settings" action (no raw "Bad state:").
8. Health-access-denied → calm state + "Try again" (`HealthAccessDeniedException`).

---

## 6. What remains
**Code-fixable (fresh session; none block function):**
- Medium/low polish: `Semantics(header: true)` on section titles, `semanticsLabel` on spinners, gemma download `onCancel`, `_MetricTile` fixed 160px width at large text scale, additional consent/crisis widget tests (gate, crisis routing, settings persistence).

**External blockers (NOT code — need hardware / accounts / legal):**
- **On-device Gemma actually generating text** — needs a physical device + multi-GB model download (simulator can't; MediaPipe pod is device-arm64). The not-installed UX is handled; a real reflection is unproven.
- **Real HealthKit reads + code signing** — needs an Apple Developer account ($99) + a HealthKit-entitled provisioning profile.
- **WCAG conformance *claim*** — code is hardened, but a conformance claim needs manual VoiceOver/TalkBack testing on a device.
- **Digital-health attorney review** (incl. the Nevada "conversation-as-therapy" question about the dashboard free-text "ask" field) + **form an LLC**. Non-negotiable pre-launch.

---

## 7. Gotchas (read before editing)
- **DEVICE-UNVERIFIED code**: `gemma_runtime.dart` + `health_repository_adapter.dart` compile against the real installed APIs and pass the iOS build, but have NOT run on hardware.
- **Static disclaimer strings** (`kLegalDisclaimer` in ui/widgets.dart) deliberately contain "diagnose/treat" — they are PROTECTIVE legal language and must NEVER pass through SafetyFilter. Only dynamic LLM output is filtered.
- The **system prompt** forbids banned words by abstract *category* (so the prompt passes its own filter). Do NOT add generic medical words ("illness"/"condition"/"medical") to the banned lexicon — only specific disease NAMES belong in `conditionNames`.
- Parallel-build discipline used this session: agents author file-disjoint sets and run only read-only `dart analyze`; the full `flutter test`/`build` runs centrally (concurrent runs corrupt the shared `.dart_tool`/`build` cache).
