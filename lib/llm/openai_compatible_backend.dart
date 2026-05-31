// Shared transport for OpenAI-compatible LLM backends.
//
// Pure Dart + package:http (no Flutter imports). This base class holds the one
// copy of the `/v1/chat/completions` request shaping that both the self-hosted
// and cloud backends use — the only difference between them is the auth header
// (none vs. `Authorization: Bearer <user-key>`) and their human-readable name.
//
// The OpenAI chat-completions shape is the de-facto standard exposed by Ollama,
// LM Studio, vLLM and the frontier cloud APIs (MVP-SPEC.md §3), so one client
// covers every off-device backend.
//
// The http.Client is injectable (constructor param defaulting to a real client)
// so tests can supply a MockClient and never touch the network.

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:wellbeing_companion/domain/llm_backend.dart';

/// Thrown when an OpenAI-compatible backend cannot return a usable completion.
///
/// Covers transport failures, non-2xx responses, and unparseable bodies. Per
/// the [LlmBackend] contract the caller surfaces an error rather than a partial
/// or fabricated insight, so this never carries model text the safety layer
/// has not seen. It also never carries a secret (e.g. an API key).
class LlmBackendException implements Exception {
  const LlmBackendException(this.message, {this.statusCode});

  /// Human-readable description of what went wrong. Must not contain secrets.
  final String message;

  /// HTTP status code when the failure was an HTTP error response; else null.
  final int? statusCode;

  @override
  String toString() => statusCode == null
      ? 'LlmBackendException: $message'
      : 'LlmBackendException ($statusCode): $message';
}

/// Base class for backends that speak the OpenAI `/v1/chat/completions` API.
///
/// Subclasses supply [name] and [authHeaders]; everything else (request shaping,
/// transport, response parsing) lives here so there is exactly one place that
/// constructs the wire format.
abstract class OpenAiCompatibleBackend implements LlmBackend {
  OpenAiCompatibleBackend({
    required this.endpointUrl,
    required this.modelName,
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  /// Base URL of the OpenAI-compatible endpoint. May be a bare host
  /// (`http://localhost:11434`), a `/v1` root, or the full
  /// `/v1/chat/completions` path — [resolveChatCompletionsUri] normalizes it.
  final String endpointUrl;

  /// Identifier of the model to run (an Ollama tag, an LM Studio model id, a
  /// cloud model name, ...).
  final String modelName;

  final http.Client _httpClient;

  /// Extra headers merged into the request (e.g. an `Authorization` header for
  /// the cloud backend). The self-hosted backend returns an empty map. A
  /// non-secret backend returns no secret-bearing header here.
  Map<String, String> get authHeaders;

  @override
  Future<String> complete(String systemPrompt, String userPrompt) async {
    final uri = resolveChatCompletionsUri(endpointUrl);

    final payload = <String, dynamic>{
      'model': modelName,
      'messages': <Map<String, String>>[
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userPrompt},
      ],
    };

    final http.Response response;
    try {
      response = await _httpClient.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          ...authHeaders,
        },
        body: jsonEncode(payload),
      );
    } on Object catch (error) {
      // Transport-level failure (socket, DNS, TLS, ...). Surface, never fake.
      throw LlmBackendException('request to $uri failed: $error');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw LlmBackendException(
        'backend at $uri returned HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }

    return _parseContent(response.bodyBytes, uri);
  }

  /// Extracts `choices[0].message.content` from an OpenAI-compatible response.
  String _parseContent(List<int> bodyBytes, Uri uri) {
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(bodyBytes));
    } on Object catch (error) {
      throw LlmBackendException('could not decode response from $uri: $error');
    }

    if (decoded is! Map) {
      throw LlmBackendException('unexpected response shape from $uri');
    }

    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw LlmBackendException('response from $uri contained no choices');
    }

    final first = choices.first;
    if (first is! Map) {
      throw LlmBackendException('malformed choice in response from $uri');
    }

    final message = first['message'];
    if (message is! Map) {
      throw LlmBackendException('missing message in response from $uri');
    }

    final content = message['content'];
    if (content is! String) {
      throw LlmBackendException('missing content in response from $uri');
    }

    return content;
  }

  /// Normalizes [endpointUrl] to a full chat-completions URI.
  ///
  ///  * `.../v1/chat/completions` → used as-is.
  ///  * `.../v1`                  → `+ /chat/completions`.
  ///  * anything else (bare host) → `+ /v1/chat/completions`.
  ///
  /// Trailing slashes are trimmed first so all three forms resolve cleanly.
  static Uri resolveChatCompletionsUri(String endpointUrl) {
    var base = endpointUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/chat/completions')) {
      return Uri.parse(base);
    }
    if (base.endsWith('/v1')) {
      return Uri.parse('$base/chat/completions');
    }
    return Uri.parse('$base/v1/chat/completions');
  }
}
