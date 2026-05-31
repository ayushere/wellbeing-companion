// Abstract interface for an LLM backend.
//
// Pure Dart, null-safe, NO Flutter imports. Concrete implementations (on-device
// via Core ML / MLX / llama.cpp, self-hosted via an OpenAI-compatible endpoint,
// or cloud with the user's own key) live in backend modules and are selected at
// runtime per the user's BackendConfig (see backend_choice.dart).
//
// IMPORTANT: every call to a backend MUST be wrapped by the safety layer
// (MVP-SPEC.md §4) — pre-filter for crisis language, a wellness-framing system
// prompt, and a post-filter that scrubs disease/diagnosis phrasing. This
// interface deliberately knows nothing about safety so the wrapper can compose
// cleanly around any backend.

/// A pluggable large-language-model backend.
///
/// Implementations should be stateless with respect to user data: the caller
/// (the context builder + safety layer) assembles the prompts; the backend only
/// performs completion. Data minimization is the caller's contract.
abstract class LlmBackend {
  /// Human-readable identifier for this backend (e.g. "on-device", a model id,
  /// or an endpoint label). Used in UI and "this is AI" disclosures. Must never
  /// contain a secret such as an API key.
  String get name;

  /// Produces a completion for [userPrompt] under [systemPrompt].
  ///
  /// [systemPrompt] carries the wellness-framing, no-diagnosis guardrails.
  /// [userPrompt] carries the assembled signals + baselines context.
  ///
  /// Returns the raw model output. The returned text is NOT yet safe to display:
  /// the safety post-filter must run on it before it reaches the user.
  /// Implementations should throw on transport/auth failures so the caller can
  /// surface an error rather than a partial or fabricated insight.
  Future<String> complete(String systemPrompt, String userPrompt);
}
