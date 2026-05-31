// Cloud LLM backend.
//
// Pure Dart + package:http (no Flutter imports). Calls a generic frontier API
// (OpenAI, Anthropic-compatible gateways, ...) that speaks the OpenAI
// `/v1/chat/completions` shape, authenticated with the USER'S OWN API KEY.
//
// Legal / privacy posture (MVP-SPEC.md §3, §5):
//  * Cloud is the one path that sends health-derived context OFF the device, so
//    it is the FTC Health Breach Rule "disclosure" path. The UI must gate it
//    behind explicit, per-use consent before this class is ever invoked.
//  * The key is the USER'S OWN key, supplied via BackendConfig.apiKey. It is a
//    secret: it is sent ONLY to the user's chosen endpoint as a Bearer token,
//    is never logged, and never appears in [name] or any exception message.

import 'package:wellbeing_companion/llm/openai_compatible_backend.dart';

/// An [LlmBackend] that calls a cloud OpenAI-compatible API with the user's own
/// key.
///
/// Construct from a [BackendConfig] with [BackendChoice.cloud] via
/// `BackendFactory.fromConfig`. The [httpClient] is injectable so tests can
/// assert on the request (including the Authorization header) without making a
/// real network call.
class CloudBackend extends OpenAiCompatibleBackend {
  CloudBackend({
    required this.apiKey,
    required super.modelName,
    required super.endpointUrl,
    super.httpClient,
  });

  /// The user's own API key. Secret: only ever leaves this object as the Bearer
  /// token in [authHeaders], sent to the user's configured [endpointUrl].
  final String apiKey;

  /// Bearer auth with the user's own key. This is the only place the key is
  /// read; it goes solely to the user's chosen endpoint.
  @override
  Map<String, String> get authHeaders => <String, String>{
        'Authorization': 'Bearer $apiKey',
      };

  /// Identifies the backend for the "this is AI" disclosure. Deliberately omits
  /// the API key so the secret cannot leak into logs or UI.
  @override
  String get name => 'cloud ($modelName @ $endpointUrl)';
}
