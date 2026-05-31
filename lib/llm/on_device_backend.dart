// On-device LLM backend.
//
// This is the DEFAULT and the hero backend (MVP-SPEC.md §3): inference runs
// entirely on the phone via flutter_gemma, so no health-derived data ever
// leaves the device. It is the cleanest path legally and the core of the
// privacy story.
//
// The platform-specific flutter_gemma calls live behind [GemmaRuntime]
// (see gemma_runtime.dart) so this backend's logic is unit-testable with a
// fake. As with every backend, the returned text is RAW model output — the
// safety post-filter runs on it in the caller before it reaches the screen.

import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/llm/gemma_runtime.dart';

/// [LlmBackend] that runs inference on-device through a [GemmaRuntime].
///
/// Selecting [BackendChoice.onDevice] constructs this via
/// `BackendFactory.fromConfig`, which calls `OnDeviceBackend(modelName: ...)`
/// — the [runtime] defaults to a real [FlutterGemmaRuntime], so that call site
/// keeps compiling unchanged. Tests inject a fake [runtime].
class OnDeviceBackend implements LlmBackend {
  /// Creates an on-device backend for [modelName].
  ///
  /// [runtime] is injectable for testing; when omitted it defaults to the real
  /// [FlutterGemmaRuntime]. The default constructor stays
  /// `OnDeviceBackend(modelName: ...)` so `BackendFactory.fromConfig` needs no
  /// changes.
  OnDeviceBackend({required this.modelName, GemmaRuntime? runtime})
      : _runtime = runtime ?? const FlutterGemmaRuntime();

  /// Identifier of the on-device model to load (e.g. a Gemma model id).
  final String modelName;

  final GemmaRuntime _runtime;

  @override
  String get name => 'on-device ($modelName)';

  @override
  Future<String> complete(String systemPrompt, String userPrompt) async {
    if (!await _runtime.hasModel()) {
      throw StateError(
        'On-device model not installed. Download it in Settings.',
      );
    }
    return _runtime.generate(
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
    );
  }
}
