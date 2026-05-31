// Factory that turns a persisted BackendConfig into a live LlmBackend.
//
// Pure Dart + package:http (no Flutter imports). This is the single dispatch
// point the rest of the app uses: the UI persists a BackendConfig (see
// backend_choice.dart), and the context-builder / safety layer asks the factory
// for the concrete backend to run. Centralizing construction here keeps the
// BackendChoice → implementation mapping in one place.
//
// The http.Client is injectable (defaults to null → each backend creates its
// own real client) so tests can supply a MockClient end-to-end without touching
// the network.

import 'package:http/http.dart' as http;

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/domain/llm_backend.dart';
import 'package:wellbeing_companion/llm/cloud_backend.dart';
import 'package:wellbeing_companion/llm/on_device_backend.dart';
import 'package:wellbeing_companion/llm/self_hosted_backend.dart';

/// Builds the concrete [LlmBackend] for a given [BackendConfig].
class BackendFactory {
  const BackendFactory._();

  /// Returns the [LlmBackend] implementation for [config], dispatching on
  /// [BackendConfig.choice]:
  ///
  ///  * [BackendChoice.onDevice]   → [OnDeviceBackend] (default/hero stub).
  ///  * [BackendChoice.selfHosted] → [SelfHostedBackend] (user's own endpoint).
  ///  * [BackendChoice.cloud]      → [CloudBackend] (user's own key + endpoint).
  ///
  /// Throws [ArgumentError] when [config] is missing the fields its choice
  /// requires (see [BackendConfig.isValid]) — e.g. a self-hosted config with no
  /// endpoint, or a cloud config with no key. Validating here means callers get
  /// a clear failure at construction instead of a confusing one mid-request.
  ///
  /// [httpClient] is injected into the off-device backends ([selfHosted],
  /// [cloud]); pass a mock in tests. When null, each backend creates its own
  /// real client. It is ignored for [onDevice].
  static LlmBackend fromConfig(
    BackendConfig config, {
    http.Client? httpClient,
  }) {
    if (!config.isValid) {
      throw ArgumentError.value(
        config,
        'config',
        'BackendConfig is not valid for ${config.choice}: missing required '
            'field(s) (modelName, and endpointUrl/apiKey as applicable).',
      );
    }

    switch (config.choice) {
      case BackendChoice.onDevice:
        return OnDeviceBackend(modelName: config.modelName);
      case BackendChoice.selfHosted:
        return SelfHostedBackend(
          endpointUrl: config.endpointUrl!,
          modelName: config.modelName,
          httpClient: httpClient,
        );
      case BackendChoice.cloud:
        return CloudBackend(
          apiKey: config.apiKey!,
          modelName: config.modelName,
          endpointUrl: config.endpointUrl!,
          httpClient: httpClient,
        );
    }
  }
}
