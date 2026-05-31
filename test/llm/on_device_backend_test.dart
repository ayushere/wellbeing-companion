// Unit tests for OnDeviceBackend.
//
// On-device inference cannot run here (it needs native MediaPipe + a downloaded
// model), so these tests inject a FAKE GemmaRuntime and assert the backend's
// own logic: it forwards (systemPrompt, userPrompt) to runtime.generate and
// returns the result, and it throws a clear StateError when no model is active.
// The real FlutterGemmaRuntime is deliberately NOT exercised.

import 'package:flutter_test/flutter_test.dart';
import 'package:wellbeing_companion/llm/gemma_runtime.dart';
import 'package:wellbeing_companion/llm/on_device_backend.dart';

/// Records the last call and returns a scripted response (or simulates a
/// missing model). Never touches the platform.
class _FakeGemmaRuntime implements GemmaRuntime {
  _FakeGemmaRuntime({
    this.modelPresent = true,
    this.response = 'fake completion',
  });

  /// Toggles what [hasModel] reports.
  bool modelPresent;

  /// What [generate] returns when a model is present.
  String response;

  // Captured arguments from the most recent generate() call.
  String? lastSystemPrompt;
  String? lastUserPrompt;
  int? lastMaxTokens;
  int generateCallCount = 0;

  @override
  Future<bool> hasModel() async => modelPresent;

  @override
  Stream<int> downloadModel({required String url, String? hfToken}) {
    // Not used by these tests.
    return const Stream<int>.empty();
  }

  @override
  Future<String> generate({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 1024,
  }) async {
    generateCallCount++;
    lastSystemPrompt = systemPrompt;
    lastUserPrompt = userPrompt;
    lastMaxTokens = maxTokens;
    return response;
  }
}

void main() {
  group('OnDeviceBackend', () {
    test('name includes the model name and the on-device label', () {
      final backend = OnDeviceBackend(
        modelName: 'gemma-3-1b-it',
        runtime: _FakeGemmaRuntime(),
      );

      expect(backend.name, 'on-device (gemma-3-1b-it)');
    });

    test(
        'complete forwards system and user prompts to runtime.generate and '
        'returns its result', () async {
      final fake = _FakeGemmaRuntime(response: 'reflective insight text');
      final backend = OnDeviceBackend(
        modelName: 'gemma-3-1b-it',
        runtime: fake,
      );

      final result = await backend.complete('SYSTEM', 'USER');

      expect(result, 'reflective insight text');
      expect(fake.generateCallCount, 1);
      expect(fake.lastSystemPrompt, 'SYSTEM');
      expect(fake.lastUserPrompt, 'USER');
    });

    test(
        'complete throws StateError with a clear message when no model is '
        'installed', () async {
      final fake = _FakeGemmaRuntime(modelPresent: false);
      final backend = OnDeviceBackend(
        modelName: 'gemma-3-1b-it',
        runtime: fake,
      );

      await expectLater(
        backend.complete('SYSTEM', 'USER'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('model'), contains('Settings')),
          ),
        ),
      );
      // It must NOT attempt generation when no model is present.
      expect(fake.generateCallCount, 0);
    });
  });
}
