# Wellbeing Companion

A local-first, privacy-first wellbeing companion. It reads your own Apple Health
(HealthKit) and Android Health Connect data, computes a few signals on-device,
and uses a large language model **you choose** to reflect back plain-language
insight about your physical and mental wellbeing. Your data is local-first and
never leaves your device unless you explicitly opt into a cloud backend with
your own key.

This is an open-source project. The app and its safety tooling are public by
design — publishing the crisis-detection and wellness-framing guardrails is the
trust story, not an afterthought. See [docs/SAFETY.md](docs/SAFETY.md).

## Not a medical device

This app is **not a medical device and does not diagnose, treat, cure, or prevent
any medical condition**. It offers general wellness reflections only. Always
consult a healthcare professional for medical concerns. If you are in crisis or
thinking about harming yourself, you can reach the 988 Suicide & Crisis Lifeline
anytime by calling or texting 988.

## Bring your own LLM backend

You choose where the model runs. On-device is the default and the hero — nothing
leaves your phone.

1. **On-device (default)** — runs Gemma on the phone via
   [`flutter_gemma`](https://pub.dev/packages/flutter_gemma) (MediaPipe). No
   endpoint or key needed; no data leaves the device.
2. **Self-hosted** — point the app at your own OpenAI-compatible endpoint
   (Ollama / LM Studio / vLLM). A remote (non-local) endpoint triggers the same
   off-device disclosure as cloud.
3. **Cloud (advanced)** — a frontier API with your own key, **https-only**,
   behind an explicit per-use consent gate that discloses exactly what is
   transmitted before each reflection.

## Status

This repository is a **verified software slice**, not a shipped or clinically
validated product.

- **Verified:** `flutter analyze` clean, full test suite green, and an unsigned
  iOS release build compiles with the real `flutter_gemma` (MediaPipe) and
  `health` (HealthKit) plugins.
- **Device-unverified:** on-device Gemma actually generating text, and real
  HealthKit / Health Connect reads, have **not** been run on physical hardware
  (the iOS build compiles, but a real reflection / real health read is unproven).
  Code signing and store distribution are not done.
- **Pre-launch (not done):** the app is *designed* to be a non-device
  general-wellness product so it does not require FDA clearance, but a
  digital-health attorney review and forming a legal entity (LLC) are required
  before any public launch. Nothing here is legal advice.

## Getting started

Requires Flutter (3.44+). iOS builds additionally require Xcode and CocoaPods,
and target iOS 16 minimum (MediaPipe GenAI requirement).

```sh
# (macOS/Homebrew install) ensure flutter/dart are on PATH:
export PATH="/opt/homebrew/bin:$PATH"

flutter pub get
flutter analyze                  # static analysis
flutter test                     # unit + widget tests
flutter build ios --no-codesign  # unsigned iOS release build
```

The app runs end-to-end with no device tooling using an in-memory fake health
repository and seeded data, so you can exercise the full
data → metrics → safety → insight pipeline on a simulator or desktop target.

## Privacy

- **Local-first.** Health data is read on-device and stays there. The
  deterministic metrics engine computes locally; the LLM only reflects on the
  resulting numbers.
- **Encrypted at rest.** Configuration, the cloud API key (a secret, never
  logged), and mood logs are stored via the platform Keychain / Keystore.
- **One disclosure path.** Only the cloud backend (and a remote self-hosted
  endpoint) sends data off-device, and only behind explicit per-use consent.
- **No analytics / no third-party SDKs touching health data.**

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — layered architecture and the
  single data → display path.
- [docs/SAFETY.md](docs/SAFETY.md) — the non-device safety model, the four-stage
  safety pipeline, and limitations.
- [MVP-SPEC.md](MVP-SPEC.md) — the design contract (signal tiers, compliance,
  approved-phrasing library).

## License

MIT — see [LICENSE](LICENSE).
