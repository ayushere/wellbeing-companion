# MVP Spec — Local-First Whole-Person Wellbeing Companion

Working title: TBD. Open-source, privacy-first personal health reflection app.
Status: pre-build planning. Author: solo/indie dev. Last updated: 2026-05-31.

> This spec is grounded in three verified deep-research passes (signal science,
> legal/platform compliance, and FDA boundary). Claims carry confidence levels.
> The FDA section is a PLACEHOLDER pending research task `wqxsgbpji`.
> **Nothing here is legal advice. A digital-health attorney must review before launch.**

---

## 1. Concept & positioning

A local-first companion that reads the user's own Apple Health / Health Connect
data and uses an LLM to give **reflective, plain-language insight** about physical
and mental wellbeing.

- **Wellness, not therapy.** No diagnosis, no treatment, no disease claims.
- **Privacy-absolute.** Data is local-first; it never leaves the device unless the
  user explicitly opts into a cloud backend with their own key.
- **Bring-your-own LLM.** User picks the backend: on-device, self-hosted, or cloud.
- **Bridge to care, not a replacement for it.** Crisis language routes to 988.
- **Open-source.** App + safety/eval tooling public; this is the trust story and the
  distribution engine.

### Differentiator (the empty niche)
No existing OSS project combines **live continuous wearable signals + BYO-LLM-backend
+ explicit wellness-not-therapy safety framing**. OpenHealth ingests only static
clinical records; `healthai` nails the backend chooser but ships *no* medical
disclaimer. Owning all three is the wedge.

### Target user
Privacy-conscious quantified-self users on iOS/Android — the crowd that already
distrusts data-harvesting health apps and runs self-hosted services. (Demand proof
point: Welltory, 17M users, deliberately brands "beyond wellness" to dodge FDA
device territory — walk that same line.)

---

## 2. Health signals — what to surface, and how carefully

Evidence tiers from the signal-science research pass. **Tier dictates phrasing
confidence — never exceed the evidence.**

| Tier | Signals | Evidence | How to present |
|------|---------|----------|----------------|
| **1 — Ship first** | Sleep regularity / day-to-day variability, circadian timing (onset/offset drift), daily step count | High (large longitudinal study, 3-0) — strongest validated correlates of depression severity | Primary insights. Plain reflective language, lifestyle framing only. |
| **2 — Cautious** | HRV, resting heart rate | Modest (r≈-0.22), not clinical | Trend/context signals. Never a verdict. |
| **3 — Experimental** | REM sleep architecture (latency, proportion) | Single study, author COI (2-1) | Clearly labeled experimental. Not core. |
| **Do NOT claim** | Burnout, anxiety detection | No reliable physiological correlate found | App must not claim to surface these. |

All Tier-1/2 signals are directly derivable from HealthKit / Health Connect.

> **Marketing caveat:** Do NOT claim "we learn your personal baseline and that beats
> population norms" as a proven edge — that specific claim was *refuted* in
> verification (PMID 38885033, 1-2). Build per-user baselining as a reasonable design
> choice, but don't market it as established science.

---

## 3. LLM backend architecture (the defining feature)

Three user-selectable backends, abstracted behind one interface. **On-device is the
default and the hero.** This ordering is driven by the platform-rules research (§5).

```
┌─────────────────────────────────────────────────────────┐
│  Backend chooser (user-selected, persisted)              │
├─────────────────────────────────────────────────────────┤
│  1. ON-DEVICE (default)   → Core ML / MLX / llama.cpp     │  ← no data leaves device
│  2. SELF-HOSTED           → user's Ollama/LM Studio URL    │  ← OpenAI-compatible
│  3. CLOUD (advanced)      → user's own API key, gated      │  ← explicit consent
└─────────────────────────────────────────────────────────┘
```

- **On-device** — cleanest legally; sidesteps Apple's "third party must also provide
  a health/fitness service" rule entirely. Constrained by what runs on the phone.
- **Self-hosted** — user's own OpenAI-compatible endpoint (Ollama/LM Studio/vLLM).
  Whether this counts as third-party disclosure *by the app* is legally unsettled but
  low-risk (user acts as own agent).
- **Cloud** — generic frontier APIs (OpenAI/Anthropic) arguably do NOT provide a
  "health or fitness service," which is the sharpest App Store tension. Therefore:
  user's own key, behind an explicit per-use consent gate, with prominent in-app
  disclosure of exactly what's transmitted. Be ready to defend in review.

### Personalization
Inference-time only: assemble the user's recent signals + rolling baselines into
structured context / RAG. **No per-user fine-tuning** (slow, costly, doesn't
generalize — the one model that hit r=0.73 was validated only in a narrow clinical
population). Fine-tuning, if ever, is reserved for shared safety/tone behavior.

---

## 4. System architecture (layers)

```
┌──────────────────────────────────────────────────────────────┐
│ UI: insights · trends · backend chooser · consent · disclaimers │
├──────────────────────────────────────────────────────────────┤
│ SAFETY LAYER (wraps every LLM call)                            │
│  • pre-filter: crisis-language detection → 988 routing         │
│  • system prompt: wellness framing, no-diagnosis guardrails    │
│  • post-filter: scrub disease/diagnosis phrasing from output   │
│  • always-on "this is AI" + "not a medical device" disclaimer  │
├──────────────────────────────────────────────────────────────┤
│ CONTEXT BUILDER: assemble signals + baselines → structured prompt│
├──────────────────────────────────────────────────────────────┤
│ LLM BACKEND ABSTRACTION (pluggable: on-device/self-hosted/cloud)│
├──────────────────────────────────────────────────────────────┤
│ DERIVED-METRICS ENGINE (deterministic, local): sleep variability,│
│   circadian drift, rolling baselines, trend deltas             │
├──────────────────────────────────────────────────────────────┤
│ LOCAL STORE (encrypted, on-device)                             │
├──────────────────────────────────────────────────────────────┤
│ DATA INGESTION: HealthKit (iOS) · Health Connect (Android)     │
└──────────────────────────────────────────────────────────────┘
```

Key principle: **the derived-metrics engine is deterministic and local.** The LLM
only ever *reflects on* already-computed numbers — it does not compute health math,
and it never sees raw data it doesn't need (data minimization).

### Tech-stack decision (needs your call)
Both platforms need native health-API access (HealthKit / Health Connect) and ideally
on-device inference. Options:
- **Native (Swift + Kotlin)** — best health-API + on-device model support; 2 codebases.
- **Flutter / React Native** — one codebase; health + on-device LLM via plugins, with
  some native bridging.
- **Kotlin Multiplatform** — shared logic, native UI.

Recommendation to start: **native iOS first** (HealthKit + Core ML/MLX are the most
mature for the on-device hero story), Android second. Flagged as a decision point —
see open questions.

---

## 5. Compliance & safety (verified)

### Data privacy — FTC Health Breach Notification Rule (high confidence)
Non-HIPAA health apps must report breaches — and **unauthorized *disclosure*, not just
hacking, counts** (this nailed GoodRx, BetterHelp). Mitigation: local-first storage,
zero third-party sharing, no ad/analytics SDKs touching health data. The cloud backend
is the one disclosure path — gate it behind explicit consent.

### State AI-therapy laws — IL (WOPR/HB1806), NV (AB406), UT (HB452) (medium confidence)
All scope prohibitions around *clinical* activity (acting as therapist, diagnosis/
treatment). Each has a self-help carve-out; Utah needs BOTH therapy-like conversation
AND a representation that it provides therapy. A disciplined wellness app likely falls
**outside** all three. Conditions to stay outside:
- Never represent the AI as a therapist/psychiatrist/provider.
- No diagnosis/treatment/"manage your mental illness" claims (incl. marketing & ToS).
- Disclose it's AI — always-on (Utah: before first use, after 7-day gap, on request).
- Crisis routing to 988.
- Note: Nevada has a *functional* prong — simulating therapy can be covered even
  without marketing claims. Keep it "reflection," not "conversation-as-therapy."
- Penalties are real (NV: up to $15,000/instance).

### Apple App Store (high confidence)
- 5.1.2(i): clearly disclose any third-party sharing **including third-party AI**, get
  explicit permission first. Violation → removal from sale + Developer Program.
- 5.1.3(i): no using HealthKit data for ads/marketing/data-mining.
- HealthKit privacy doc: even with permission, share only with a party that **"also
  provides a health or fitness service to the user."** ← the cloud-LLM tension.
- 5.1.1(ix) "legal entity not individual" requirement was **refuted** as a hard gate
  (it's "should," likely N/A to a non-service wellness app). Solo submission not blocked.

### Google Play (high confidence) — concrete submission gates
- Data minimization to what the user reasonably expects.
- Prominent **in-app** disclosure + affirmative consent *before* accessing data
  (cannot live only in privacy policy).
- Comprehensive privacy policy at a public, non-geofenced URL (in Console + in-app).
- Complete the Play Console **Health apps declaration form**.
- Ship disclaimer: **"not a medical device and does not diagnose, treat, cure, or
  prevent any medical condition"** + "consult a healthcare professional."

### FDA general-wellness vs medical device (high confidence — primary sources)
**Verdict: with disciplined phrasing this app is a NON-DEVICE general-wellness product.**
The operative safe harbor is the healthy-lifestyle exclusion, NOT the CDS exclusion.

- **Statutory exclusion — FD&C Act §520(o)(1)(B)** (21 U.S.C. 360j(o)(1)(B), added by
  21st Century Cures Act). Conjunctive test: software qualifies only if it is "for
  maintaining or encouraging a healthy lifestyle **AND** is unrelated to the diagnosis,
  cure, mitigation, prevention, or treatment of a disease or condition." The moment
  output names/implies a disease (e.g. "depression," "anxiety disorder"), the exclusion
  is lost.
- **General Wellness: Policy for Low Risk Devices** — reissued **FINAL Jan 6, 2026**
  (docket FDA-2014-N-1039, supersedes 2019). Two-category framework. **Category 1
  expressly lists "relaxation or stress management," "sleep management," and "mental
  acuity" as permissible wellness topics.** A "claim that a product helps treat an
  anxiety disorder" is given as a *disqualifying* disease claim.
- **"See a healthcare professional" prompt is expressly PERMITTED** (verbatim, guidance
  lines 429-440) — but ONLY if it: (i) names no specific disease/condition; (ii) does
  not characterize output as abnormal/pathological/diagnostic; (iii) includes no clinical
  thresholds, diagnoses, or treatment recommendations; (iv) provides no ongoing
  disease-management alerts. Our 988 routing must live within these limits.
- **CDS exclusion §520(o)(1)(E) does NOT apply** to this app — it is HCP-facing by its
  terms, and our app is consumer-facing. So we live entirely under the general-wellness
  exclusion. (Failing CDS ≠ automatically a device; the wellness exclusion still governs.)
- **2026 CDS guidance — AI-transparency emphasis** (medium confidence, single law-firm
  source): "the greater the extent to which the software is a black box... the greater
  the risk that FDA will assert that the product is a medical device." Design
  implication: surface *which of the user's own signals* drove each insight — framed as
  a reviewable reflection, never an opaque verdict.

**What TRIPS it into a regulated device** (hard avoid-list):
- Naming/implying a clinical condition ("you may have depression / an anxiety disorder /
  insomnia / a disorder").
- Characterizing data as "abnormal," "pathological," or "diagnostic."
- Asserting detection, screening, prediction, or monitoring of a disease.
- Clinical thresholds, diagnostic scoring, or risk-of-disease outputs.
- Treatment recommendations or directing medical management.
- Framing the LLM as interpreting physiological signals (HRV/HR/sleep) *for a
  diagnosis/treatment purpose*.
- Claims of clinical/medical-grade accuracy or device substitution.

> **Refuted — do NOT rely on:** FDA does *not* affirmatively bless displaying
> "values/ranges/trends/baselines" for HRV/HR (refuted 0-3). Trend-display UI is a
> reasonable design choice but is *not* explicitly authorized — keep it neutral and
> non-diagnostic, don't lean on FDA having sanctioned it.

> **Residual FDA questions for the attorney** (genuinely unresolved):
> 1. Is "low mood" / "patterns associated with low mood" permissible Category 1
>    language, or an implied condition reference that exits the safe harbor?
> 2. Does multi-signal LLM *synthesis* (HRV+sleep+activity+mood → one insight) edge
>    toward the §520(o)(1)(E) "signal acquisition system" carve-out?
> 3. Does the 2026 AI-transparency emphasis impose any expectation on a *non-device*
>    wellness app's LLM (disclosing inputs/logic)?
> 4. Substantive content delta of the Jan 6 2026 reissue vs administrative re-posting.

### Entity & counsel
- Form a simple **LLC** for personal-liability protection (prudence, not a store gate).
- **Budget for a few hours of a digital-health attorney before launch.** Non-optional.
  Scope: (1) FDA wellness-vs-device line for exact phrasings, (2) own-key/self-hosted =
  third-party disclosure?, (3) liability review of disclaimers + ToS.

---

## 6. MVP scope (v1)

**In:**
- Read HealthKit / Health Connect: sleep, steps, HRV, RHR, self-logged mood.
- Local deterministic derived metrics: sleep variability, circadian drift, rolling
  baselines, trend deltas.
- Backend chooser (on-device default · self-hosted · cloud-with-key).
- Reflective insight generation with strict wellness system prompt.
- Safety layer: crisis detection → 988, output filtering, always-on disclaimers.
- Consent flow + privacy policy + "not a medical device" disclaimer.
- Encrypted local-first storage.

**Out (later):**
- REM-architecture insights (Tier 3, experimental).
- Android (if iOS-first chosen).
- Any social, sharing, or cloud-sync features.
- Youth/minor users (sharply higher regulatory bar — adults only at launch).

---

## 7. Open-source go-to-market
- Open-source the app **and** the safety/eval tooling — publishing your crisis-detection
  benchmarks and wellness-framing guardrails is itself the trust asset that the failed
  "AI-first hype" players lacked.
- Lead with the privacy architecture ("your data never leaves your device").
- Seed in quantified-self and self-hosting communities (the people who *want* a
  bring-your-own-model health app).

---

## 8. Top risks to manage
1. **FDA line** — pending research; conservative phrasing until resolved + attorney sign-off.
2. **Cloud-backend store approval** — Apple's "health/fitness service" rule; default to
   on-device, gate cloud, be ready to defend.
3. **Retention/engagement** — known structural weakness of consumer health apps (the
   specific "70% churn" stat was refuted, so don't cite it — but the risk is real).
4. **Personal liability** — solo dev, no shield; LLC + counsel + disciplined non-diagnostic
   scope are the mitigations.
5. **Fast-moving law** — state AI-mental-health statutes are changing; re-verify before launch.

---

## 9. Open questions (decisions needed)
- **Tech stack:** native iOS-first (recommended) vs cross-platform from day one?
- **On-device model:** which model/runtime for the default backend (MLX, llama.cpp, Core ML)?
- **Working name / brand.**

---

## Appendix A — Approved phrasing library (drives the LLM safety layer)

This is the operational core of staying non-device. It feeds two places: (1) the LLM
**system prompt** (rules + tone), and (2) the **output post-filter** (reject anything
that violates the avoid-list). Confidence: the *rule* is high (primary statute +
Jan 2026 FDA guidance); the *exact sentences* are illustrative applications, not a
verbatim FDA-approved phrasebook — the attorney confirms edge wording.

### The general rule
Safe (Category 1, non-device) = describe the user's **own data** in neutral terms and
tie it to a **general state of health or a healthy activity**, WITHOUT (a) naming or
implying a disease/condition, (b) characterizing data as abnormal/pathological/
diagnostic, (c) asserting detection/screening/prediction of disease, or (d) recommending
treatment.

### Worked examples

| Signal | ✅ Compliant | ❌ Non-compliant |
|--------|-------------|-----------------|
| **Sleep** | "Your sleep timing varied a lot this week; consistent sleep supports overall wellbeing." | "Your sleep pattern suggests insomnia / suggests you may be depressed." |
| **Circadian** | "Your bedtime has drifted later over two weeks — steadier timing can help you feel more rested." | "Your circadian disruption indicates a mood disorder." |
| **Activity** | "Your activity is below your usual baseline — even short walks support how you feel." | "Your low activity is a symptom of clinical depression — consider treatment." |
| **Mood** | "You've logged feeling low several days alongside less sleep; rest and movement often help mood." | "These signs indicate clinical depression — start treatment." / "Your data shows you have an anxiety disorder." |

### Vocabulary rules
- **Banned words in output:** depression, anxiety disorder, insomnia, disorder, clinical,
  diagnos\*, pathological, abnormal, symptom, screen/screening, treat/treatment.
- **Safe framing verbs:** "you've logged," "your data shows," "tends to," "supports,"
  "can help you feel."
- **Borderline — soften:** "patterns associated with low mood" → prefer "you've reported
  feeling low this week." Keep "low mood" as a plain wellbeing descriptor, never a proxy
  diagnosis.

### "See a professional" prompt — allowed, with strict limits
Permitted (FDA guidance, verbatim conditions) ONLY if it: names no disease; does not call
output abnormal/pathological/diagnostic; states no clinical thresholds/diagnoses/
treatment; gives no ongoing disease-management alerts.
- ✅ "If this feels persistent, it may help to check in with a healthcare professional."
- ❌ "Your data shows you may have depression — see a doctor for treatment."

### Crisis routing (988)
Safety information, NOT detection/diagnosis of a condition. Trigger on explicit
crisis *language the user types*, not on inferring a clinical state from signals.
- ✅ "If you're in crisis or thinking about harming yourself, you can reach the 988
  Suicide & Crisis Lifeline anytime by calling or texting 988." (static, always-available)
- ❌ "Your data indicates you are at risk of self-harm." (inference = device territory)

### Transparency (2026 CDS posture)
Every insight surfaces **which of the user's own signals drove it**, framed as a
reflection the user evaluates — never an opaque verdict. Reduces "black box" device risk.
