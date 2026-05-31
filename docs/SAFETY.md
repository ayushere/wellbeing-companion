# Safety & compliance model

Publishing this model is the point: an open, auditable account of how the app
stays a general-wellness tool rather than a medical device. **Nothing here is
legal advice**, and a digital-health attorney review is required before launch
(see Limitations).

## Non-device positioning

The app is designed as a **non-device general-wellness product** under the
healthy-lifestyle exclusion (FD&C Act §520(o)(1)(B); FDA *General Wellness:
Policy for Low Risk Devices*, final Jan 6 2026). The statutory test is
conjunctive: software qualifies only if it is for maintaining/encouraging a
healthy lifestyle **and** is unrelated to the diagnosis, cure, mitigation,
prevention, or treatment of a disease. The moment output names or implies a
disease, the exclusion is lost.

So the app's entire posture depends on disciplined phrasing — and that
discipline is enforced in code, not left to the model's goodwill.

## The four-stage safety pipeline

Every reflection passes through, in order:

1. **Crisis pre-filter** — `CrisisDetector.detect()` runs on *user-typed text
   only*. Crisis is never inferred from health signals (inference from
   physiological data would be device territory). On a match, the app surfaces
   the static 988 message and makes no LLM call.
2. **Wellness system prompt** — `wellnessSystemPrompt`
   (`lib/insight/system_prompt.dart`) frames the model: reflect only on the
   user's own numbers in everyday language about rest, movement, and feeling;
   never name a condition, never call data abnormal, never recommend care.
3. **Output post-filter** — `SafetyFilter.check()` (`lib/safety/safety_filter.dart`)
   is deterministic policy code (no LLM) that rejects any text containing a
   banned stem or named condition. A rejected result carries an empty
   `sanitized` string, so blocked text can never reach the user even if a caller
   ignores the `allowed` flag.
4. **Retry then fallback** — on a block, `InsightService` retries once with a
   stricter reminder; a second block returns a fixed safe fallback. Raw blocked
   text is never returned.

## Banned vocabulary, by category not by leak

The post-filter holds the literal banned list (disease names, `diagnos*`,
`abnormal`, `symptom`, `treat*`, etc.). The **system prompt deliberately does
not enumerate those words** — it forbids them by abstract category — so the
prompt itself contains no banned stem and passes its own filter. Only specific
disease *names* belong in the filter's condition list; generic protective words
("medical", "condition") are intentionally excluded.

## Static disclaimers bypass the filter — on purpose

The required legal disclaimer ("not a medical device and does not **diagnose,
treat**, cure, or prevent any medical condition") deliberately contains banned
words because it is *protective* language. These static strings are rendered
verbatim and are **never** routed through `SafetyFilter`. Only dynamic LLM
output is filtered.

## Crisis routing (988)

Static safety information, always available in the UI, and triggered only by
explicit crisis language the user types — never by reading health signals. The
message names no condition and makes no diagnosis.

## Transparency

Every insight carries `Insight.drivers` — which of the user's own signals
produced it — surfaced in the UI as chips. A reviewable reflection, never an
opaque verdict. This addresses the 2026 emphasis on reducing "black box" risk.

## Privacy (FTC Health Breach Rule)

Local-first; the deterministic metrics engine runs on-device. Only the cloud
backend (and a remote self-hosted endpoint) sends data off-device, and only
behind explicit per-use consent. Cloud endpoints are https-only so the API key
and prompt content are never sent in cleartext. Config, secrets, and mood logs
are encrypted at rest via the platform Keychain / Keystore. No analytics or
third-party SDKs touch health data.

## Limitations — what this is NOT

- **Not clinically validated.** The signal-to-wellbeing relationships are
  framed as general lifestyle reflection, not as validated clinical measures.
- **Device-unverified.** On-device generation and real HealthKit / Health
  Connect reads have not been run on physical hardware.
- **Not yet legally cleared to launch.** The non-device design avoids the need
  for FDA clearance, but a digital-health attorney review (including residual
  edge questions in `MVP-SPEC.md` §5) and forming a legal entity are required
  pre-launch.
- **Not legal advice.** This document describes design intent, not a legal
  determination.

See [MVP-SPEC.md](../MVP-SPEC.md) §5 and Appendix A for the full compliance
analysis and approved-phrasing library.
