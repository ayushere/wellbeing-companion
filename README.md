# wellbeing_companion

A local-first, privacy-first wellbeing companion. It reads your own Apple Health
(HealthKit) and Android Health Connect data, computes a few signals on-device,
and uses a large language model you choose to reflect back plain-language insight
about your physical and mental wellbeing. Your data is local-first and never
leaves your device unless you explicitly opt into a cloud backend with your own
key.

This is an open-source project. The app and its safety/eval tooling are public
by design — publishing the crisis-detection benchmarks and wellness-framing
guardrails is the trust story, not an afterthought.

## Not a medical device

This app is **not a medical device and does not diagnose, treat, cure, or prevent
any medical condition**. It offers general wellness reflections only. Always
consult a healthcare professional for medical concerns. If you are in crisis or
thinking about harming yourself, you can reach the 988 Suicide & Crisis Lifeline
anytime by calling or texting 988.

## Bring your own LLM backend

You choose where the model runs. On-device is the default and the hero — nothing
leaves your phone.

1. **On-device (default)** — runs a model on the phone (Core ML / MLX /
   llama.cpp). No endpoint or key needed; no data leaves the device.
2. **Self-hosted** — point the app at your own OpenAI-compatible endpoint
   (Ollama / LM Studio / vLLM).
3. **Cloud (advanced)** — a frontier API with your own key, behind an explicit
   per-use consent gate that discloses exactly what is transmitted.

## Build status

Pure-Dart core authored (domain models, derived-metrics engine, backend
abstraction, safety layer); device tooling pending (HealthKit / Health Connect
native setup and on-device model integration).
