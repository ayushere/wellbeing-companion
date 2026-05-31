// Self-hosted LLM backend.
//
// Pure Dart + package:http (no Flutter imports). Targets the user's OWN
// OpenAI-compatible endpoint — Ollama, LM Studio, or vLLM all expose the same
// `/v1/chat/completions` shape, so this one class covers every self-hosted
// runtime (MVP-SPEC.md §3).
//
// Privacy posture: self-hosted points at infrastructure the user controls (the
// user acts as their own agent, MVP-SPEC.md §3), so this path is NOT treated as
// off-device third-party disclosure. No API key is sent: local runtimes are
// unauthenticated by default. If a user's self-hosted endpoint needs a key,
// that is the cloud backend's job (it carries the Authorization header).

import 'package:wellbeing_companion/llm/openai_compatible_backend.dart';

/// An [LlmBackend] that calls the user's own OpenAI-compatible endpoint.
///
/// Construct from a [BackendConfig] with [BackendChoice.selfHosted] via
/// `BackendFactory.fromConfig`. The [httpClient] is injectable so tests run
/// fully offline.
class SelfHostedBackend extends OpenAiCompatibleBackend {
  SelfHostedBackend({
    required super.endpointUrl,
    required super.modelName,
    super.httpClient,
  });

  /// Self-hosted runtimes are unauthenticated by default, so no auth header is
  /// sent. (A self-hosted endpoint that requires a key should be configured as
  /// the cloud backend, which carries the bearer token.)
  @override
  Map<String, String> get authHeaders => const <String, String>{};

  /// Surfaces the model and endpoint for the "this is AI" disclosure. Carries
  /// no secret — self-hosted holds no API key.
  @override
  String get name => 'self-hosted ($modelName @ $endpointUrl)';
}
