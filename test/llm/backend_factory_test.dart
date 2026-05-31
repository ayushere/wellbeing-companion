// Tests for the LLM backend abstraction.
//
// Two concerns (matching the module brief):
//  1. BackendFactory.fromConfig returns the correct concrete type per
//     BackendChoice, and rejects invalid configs.
//  2. The OpenAI-compatible backends (self-hosted + cloud) shape the
//     `/v1/chat/completions` request correctly — verified by injecting a
//     MockClient so no test ever touches the network.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/llm/backend_factory.dart';
import 'package:wellbeing_companion/llm/cloud_backend.dart';
import 'package:wellbeing_companion/llm/on_device_backend.dart';
import 'package:wellbeing_companion/llm/openai_compatible_backend.dart';
import 'package:wellbeing_companion/llm/self_hosted_backend.dart';

/// Builds a MockClient that records the single request it receives and replies
/// with a canned OpenAI-compatible body containing [content].
({MockClient client, List<http.Request> captured}) recordingClient(
  String content, {
  int statusCode = 200,
}) {
  final captured = <http.Request>[];
  final client = MockClient((request) async {
    captured.add(request);
    return http.Response(
      jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': content},
          },
        ],
      }),
      statusCode,
      headers: const {'content-type': 'application/json'},
    );
  });
  return (client: client, captured: captured);
}

void main() {
  group('BackendFactory.fromConfig — dispatch by choice', () {
    test('onDevice → OnDeviceBackend', () {
      final backend = BackendFactory.fromConfig(
        const BackendConfig.onDevice(modelName: 'phi-3-mini'),
      );
      expect(backend, isA<OnDeviceBackend>());
      expect(backend.name, contains('on-device'));
    });

    test('selfHosted → SelfHostedBackend', () {
      final backend = BackendFactory.fromConfig(
        const BackendConfig(
          choice: BackendChoice.selfHosted,
          endpointUrl: 'http://localhost:11434',
          modelName: 'llama3',
        ),
      );
      expect(backend, isA<SelfHostedBackend>());
    });

    test('cloud → CloudBackend', () {
      final backend = BackendFactory.fromConfig(
        const BackendConfig(
          choice: BackendChoice.cloud,
          endpointUrl: 'https://api.example.com',
          apiKey: 'sk-user-key',
          modelName: 'gpt-4o-mini',
        ),
      );
      expect(backend, isA<CloudBackend>());
    });

    test('throws ArgumentError on invalid config (selfHosted w/o endpoint)', () {
      expect(
        () => BackendFactory.fromConfig(
          const BackendConfig(
            choice: BackendChoice.selfHosted,
            modelName: 'llama3',
          ),
        ),
        throwsArgumentError,
      );
    });

    test('throws ArgumentError on invalid config (cloud w/o apiKey)', () {
      expect(
        () => BackendFactory.fromConfig(
          const BackendConfig(
            choice: BackendChoice.cloud,
            endpointUrl: 'https://api.example.com',
            modelName: 'gpt-4o-mini',
          ),
        ),
        throwsArgumentError,
      );
    });

    test('throws ArgumentError on cloud config with cleartext http endpoint',
        () {
      // New transport rule: the cloud path forbids http (would expose the
      // Bearer key + health-derived prompt content off-device).
      expect(
        () => BackendFactory.fromConfig(
          const BackendConfig(
            choice: BackendChoice.cloud,
            endpointUrl: 'http://api.example.com',
            apiKey: 'sk-user-key',
            modelName: 'gpt-4o-mini',
          ),
        ),
        throwsArgumentError,
      );
    });

    test('injected client flows through to the cloud backend', () async {
      final rec = recordingClient('hi');
      final backend = BackendFactory.fromConfig(
        const BackendConfig(
          choice: BackendChoice.cloud,
          endpointUrl: 'https://api.example.com',
          apiKey: 'sk-user-key',
          modelName: 'gpt-4o-mini',
        ),
        httpClient: rec.client,
      );
      await backend.complete('sys', 'usr');
      expect(rec.captured, hasLength(1));
    });
  });

  group('SelfHostedBackend — request shaping', () {
    test('POSTs system+user messages and parses choices[0].message.content',
        () async {
      final rec = recordingClient('reflective insight');
      final backend = SelfHostedBackend(
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
        httpClient: rec.client,
      );

      final out = await backend.complete('SYSTEM PROMPT', 'USER PROMPT');

      expect(out, 'reflective insight');
      expect(rec.captured, hasLength(1));
      final req = rec.captured.single;

      expect(req.method, 'POST');
      expect(req.url.toString(),
          'http://localhost:11434/v1/chat/completions');
      expect(req.headers['Content-Type'], contains('application/json'));

      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['model'], 'llama3');
      final messages = body['messages'] as List;
      expect(messages, hasLength(2));
      expect(messages[0], {'role': 'system', 'content': 'SYSTEM PROMPT'});
      expect(messages[1], {'role': 'user', 'content': 'USER PROMPT'});
    });

    test('sends no Authorization header', () async {
      final rec = recordingClient('x');
      final backend = SelfHostedBackend(
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
        httpClient: rec.client,
      );
      await backend.complete('s', 'u');
      expect(rec.captured.single.headers.containsKey('Authorization'), isFalse);
    });

    test('name carries no secret and identifies the model', () {
      final backend = SelfHostedBackend(
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
      );
      expect(backend.name, contains('llama3'));
    });
  });

  group('CloudBackend — request shaping', () {
    test('adds Authorization: Bearer <user key> and shapes the body',
        () async {
      final rec = recordingClient('cloud insight');
      final backend = CloudBackend(
        apiKey: 'sk-user-key',
        endpointUrl: 'https://api.example.com/v1',
        modelName: 'gpt-4o-mini',
        httpClient: rec.client,
      );

      final out = await backend.complete('SYS', 'USR');

      expect(out, 'cloud insight');
      final req = rec.captured.single;
      expect(req.method, 'POST');
      // `/v1` root is normalized to the full chat-completions path.
      expect(req.url.toString(),
          'https://api.example.com/v1/chat/completions');
      expect(req.headers['Authorization'], 'Bearer sk-user-key');

      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['model'], 'gpt-4o-mini');
      final messages = body['messages'] as List;
      expect(messages[0]['content'], 'SYS');
      expect(messages[1]['content'], 'USR');
    });

    test('name never leaks the API key', () {
      final backend = CloudBackend(
        apiKey: 'sk-super-secret',
        endpointUrl: 'https://api.example.com',
        modelName: 'gpt-4o-mini',
      );
      expect(backend.name.contains('sk-super-secret'), isFalse);
      expect(backend.name, contains('gpt-4o-mini'));
    });
  });

  group('OpenAiCompatibleBackend — endpoint normalization', () {
    test('bare host gets /v1/chat/completions appended', () {
      expect(
        OpenAiCompatibleBackend.resolveChatCompletionsUri(
                'http://localhost:1234')
            .toString(),
        'http://localhost:1234/v1/chat/completions',
      );
    });

    test('/v1 root gets /chat/completions appended', () {
      expect(
        OpenAiCompatibleBackend.resolveChatCompletionsUri(
                'https://api.example.com/v1/')
            .toString(),
        'https://api.example.com/v1/chat/completions',
      );
    });

    test('full path is used as-is', () {
      expect(
        OpenAiCompatibleBackend.resolveChatCompletionsUri(
                'https://api.example.com/v1/chat/completions')
            .toString(),
        'https://api.example.com/v1/chat/completions',
      );
    });
  });

  group('OpenAiCompatibleBackend — error handling', () {
    test('non-2xx throws LlmBackendException with the status code', () async {
      final rec = recordingClient('nope', statusCode: 500);
      final backend = SelfHostedBackend(
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
        httpClient: rec.client,
      );
      await expectLater(
        backend.complete('s', 'u'),
        throwsA(isA<LlmBackendException>()
            .having((e) => e.statusCode, 'statusCode', 500)),
      );
    });

    test('transport failure is wrapped in LlmBackendException', () async {
      final client = MockClient((_) async => throw Exception('socket down'));
      final backend = SelfHostedBackend(
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
        httpClient: client,
      );
      await expectLater(
        backend.complete('s', 'u'),
        throwsA(isA<LlmBackendException>()),
      );
    });

    test('missing choices throws LlmBackendException', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({'choices': <dynamic>[]}),
            200,
            headers: const {'content-type': 'application/json'},
          ));
      final backend = SelfHostedBackend(
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama3',
        httpClient: client,
      );
      await expectLater(
        backend.complete('s', 'u'),
        throwsA(isA<LlmBackendException>()),
      );
    });
  });

}
