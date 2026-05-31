// Backend selection for the LLM abstraction.
//
// Pure Dart, null-safe, NO Flutter imports.
//
// Three user-selectable backends (MVP-SPEC.md §3). On-device is the default and
// the hero: no data leaves the device. Self-hosted and cloud are opt-in. Cloud
// requires the user's own key behind explicit per-use consent (MVP-SPEC.md §5,
// FTC Health Breach Rule — the cloud path is the one disclosure path).

/// Which LLM backend the user has selected.
///
///  * [onDevice]   — Core ML / MLX / llama.cpp on the phone. Default & hero.
///                   No endpoint or key needed; nothing leaves the device.
///  * [selfHosted] — the user's own OpenAI-compatible endpoint (Ollama /
///                   LM Studio / vLLM). Requires [BackendConfig.endpointUrl].
///  * [cloud]      — a generic frontier API with the user's own key, gated by
///                   explicit consent. Requires endpoint + key.
enum BackendChoice {
  onDevice,
  selfHosted,
  cloud,
}

/// Immutable configuration for the selected backend.
///
/// Persisted to encrypted local storage. [apiKey] is a secret: never log it,
/// never include it in insight text, and only transmit it to the user's chosen
/// endpoint. [endpointUrl] and [apiKey] are null for [BackendChoice.onDevice].
class BackendConfig {
  const BackendConfig({
    required this.choice,
    this.endpointUrl,
    this.apiKey,
    required this.modelName,
  });

  /// Convenience constructor for the default on-device backend.
  const BackendConfig.onDevice({required this.modelName})
      : choice = BackendChoice.onDevice,
        endpointUrl = null,
        apiKey = null;

  final BackendChoice choice;

  /// Base URL of an OpenAI-compatible endpoint. Required for [selfHosted] and
  /// [cloud]; null for [onDevice].
  final String? endpointUrl;

  /// The user's own API key. Required for [cloud]; typically null for
  /// [selfHosted] (local) and always null for [onDevice]. Treat as a secret.
  final String? apiKey;

  /// Identifier of the model to run (e.g. an on-device model id, an Ollama tag,
  /// or a cloud model name).
  final String modelName;

  /// True when the selected backend sends data off the device.
  ///
  /// This drives the off-device disclosure surface (MVP-SPEC.md §A9). It is true
  /// whenever the chosen transport can carry health-derived prompt content to a
  /// host the user does not control:
  ///
  ///  * [cloud]      — always off-device: a frontier API the user does not own.
  ///  * [selfHosted] — off-device ONLY when [endpointUrl] points at a REMOTE
  ///                   host. A loopback/private-network endpoint (the user's own
  ///                   Ollama/LM Studio box, see [_isLocalHost]) stays on the
  ///                   user's infrastructure; a public host does not.
  ///  * [onDevice]   — never leaves the phone.
  ///
  /// An unparseable or hostless [selfHosted] endpoint is treated as REMOTE
  /// (off-device) so an ambiguous config never silently suppresses the
  /// disclosure.
  bool get sendsDataOffDevice {
    switch (choice) {
      case BackendChoice.onDevice:
        return false;
      case BackendChoice.cloud:
        return true;
      case BackendChoice.selfHosted:
        return !_isLocalHost(endpointUrl);
    }
  }

  /// True when this configuration has the fields its [choice] requires.
  ///
  ///  * [onDevice]   — always valid (only needs a [modelName]).
  ///  * [selfHosted] — needs a non-empty [endpointUrl]. `http` is allowed: this
  ///                   path is meant for loopback/private hosts (Ollama, LM
  ///                   Studio) where there is no public network in between.
  ///  * [cloud]      — needs an [apiKey] AND an [endpointUrl] that is a valid
  ///                   `https` URL. Cleartext (`http`/other) is REJECTED here:
  ///                   the cloud request carries the `Bearer` API key plus all
  ///                   health-derived prompt content, so sending it over
  ///                   cleartext would expose both to any on-path observer.
  ///                   Under the FTC Health Breach Rule that is an unauthorized
  ///                   disclosure, and neither Android nor desktop enforces
  ///                   App Transport Security, so TLS cannot be assumed — it
  ///                   must be required.
  bool get isValid {
    if (modelName.isEmpty) return false;
    switch (choice) {
      case BackendChoice.onDevice:
        return true;
      case BackendChoice.selfHosted:
        return endpointUrl != null && endpointUrl!.isNotEmpty;
      case BackendChoice.cloud:
        return apiKey != null &&
            apiKey!.isNotEmpty &&
            _isHttpsUrl(endpointUrl);
    }
  }

  /// True when [url] parses to an absolute `https` URL with a non-empty host.
  ///
  /// Used to bar cleartext on the [cloud] path (see [isValid]). A bare `https://`
  /// (no host) or any non-`https` scheme returns false.
  static bool _isHttpsUrl(String? url) {
    if (url == null || url.isEmpty) return false;
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    return uri.scheme.toLowerCase() == 'https' && uri.host.isNotEmpty;
  }

  /// True when [url]'s host is loopback or on a private network — i.e. the
  /// request never crosses a public network and is not an off-device disclosure.
  ///
  /// Treated as local: `localhost`, `127.0.0.1`, `::1`, `0.0.0.0`, any host
  /// ending in `.local`, and the RFC 1918 IPv4 ranges 10.0.0.0/8,
  /// 172.16.0.0/12, and 192.168.0.0/16. Anything else — including a null or
  /// unparseable URL — is treated as REMOTE for safety (see
  /// [sendsDataOffDevice]).
  static bool _isLocalHost(String? url) {
    if (url == null || url.isEmpty) return false;
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '0.0.0.0') {
      return true;
    }
    if (host.endsWith('.local')) return true;
    return _isPrivateIpv4(host);
  }

  /// True when [host] is a dotted-quad IPv4 address inside an RFC 1918 private
  /// range (10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16).
  static bool _isPrivateIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255) return false;
      octets.add(value);
    }
    if (octets[0] == 10) return true;
    if (octets[0] == 192 && octets[1] == 168) return true;
    if (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) return true;
    return false;
  }

  BackendConfig copyWith({
    BackendChoice? choice,
    String? endpointUrl,
    String? apiKey,
    String? modelName,
  }) {
    return BackendConfig(
      choice: choice ?? this.choice,
      endpointUrl: endpointUrl ?? this.endpointUrl,
      apiKey: apiKey ?? this.apiKey,
      modelName: modelName ?? this.modelName,
    );
  }

  /// Returns a copy with [endpointUrl] and/or [apiKey] explicitly cleared.
  /// Useful when switching to [BackendChoice.onDevice], which must hold no
  /// endpoint or secret.
  BackendConfig clearedFor(BackendChoice newChoice) {
    return BackendConfig(
      choice: newChoice,
      endpointUrl: newChoice == BackendChoice.onDevice ? null : endpointUrl,
      apiKey: newChoice == BackendChoice.onDevice ? null : apiKey,
      modelName: modelName,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackendConfig &&
          other.choice == choice &&
          other.endpointUrl == endpointUrl &&
          other.apiKey == apiKey &&
          other.modelName == modelName;

  @override
  int get hashCode => Object.hash(choice, endpointUrl, apiKey, modelName);

  /// Never includes [apiKey] — secrets must not leak into logs.
  @override
  String toString() => 'BackendConfig(choice: $choice, '
      'endpointUrl: $endpointUrl, '
      'apiKey: ${apiKey == null ? null : '***'}, '
      'modelName: $modelName)';
}
