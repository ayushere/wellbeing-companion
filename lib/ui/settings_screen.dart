// Settings screen — the backend chooser.
//
// Three backends (MVP-SPEC.md §3):
//  * on-device (DEFAULT, hero): a "Download model" button + progress bar driven
//    by GemmaRuntime.downloadModel. Nothing leaves the device.
//  * self-hosted: the user's own OpenAI-compatible endpoint URL. Points at the
//    user's own infrastructure — not treated as off-device disclosure.
//  * cloud: the user's own API key, BEHIND an explicit per-use consent gate that
//    prominently discloses exactly what is transmitted off-device. Only cloud
//    sets BackendConfig.sendsDataOffDevice == true.
//
// The chosen BackendConfig is persisted via [BackendConfigNotifier.setConfig]
// (apiKey encrypted at rest, never logged).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/ui/widgets.dart';

/// A safe, ungated default model URL placeholder. Real model URLs are supplied
/// by the user/distribution; we never hardcode a HuggingFace token.
const String _kDefaultModelUrl =
    'https://huggingface.co/google/gemma-2b-it-task/resolve/main/gemma.task';

/// Lets the user pick and configure the LLM backend.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _endpoint;
  late final TextEditingController _apiKey;
  late final TextEditingController _modelName;
  late final TextEditingController _modelUrl;

  // On-device download progress (null = not downloading).
  int? _downloadProgress;
  StreamSubscription<int>? _downloadSub;
  String? _downloadError;

  // Cloud per-use consent gate. Must be checked to persist a cloud config.
  bool _cloudConsent = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(backendConfigProvider);
    _endpoint = TextEditingController(text: config.endpointUrl ?? '');
    _apiKey = TextEditingController(text: config.apiKey ?? '');
    _modelName = TextEditingController(text: config.modelName);
    _modelUrl = TextEditingController(text: _kDefaultModelUrl);
  }

  @override
  void dispose() {
    _downloadSub?.cancel();
    _endpoint.dispose();
    _apiKey.dispose();
    _modelName.dispose();
    _modelUrl.dispose();
    super.dispose();
  }

  Future<void> _select(BackendChoice choice) async {
    final current = ref.read(backendConfigProvider);
    // clearedFor drops endpoint/key when moving to on-device.
    var next = current.clearedFor(choice);
    // Keep the text fields' current values for self-hosted/cloud.
    next = next.copyWith(
      modelName: _modelName.text.trim().isEmpty
          ? next.modelName
          : _modelName.text.trim(),
      endpointUrl: choice == BackendChoice.onDevice
          ? null
          : _endpoint.text.trim().isEmpty
              ? null
              : _endpoint.text.trim(),
      apiKey: choice == BackendChoice.cloud
          ? (_apiKey.text.trim().isEmpty ? null : _apiKey.text.trim())
          : null,
    );

    // Cloud requires explicit per-use consent before we persist it.
    if (choice == BackendChoice.cloud && !_cloudConsent) {
      setState(() {}); // ensure the gate is rendered/required
      return;
    }
    // Cloud must use https: the request carries the Bearer API key plus all
    // health-derived prompt content, so a cleartext endpoint would expose both
    // off-device (FTC Health Breach Rule). Block it before anything is saved.
    if (choice == BackendChoice.cloud && !_isHttpsEndpoint(next.endpointUrl)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cloud endpoints must use https://')),
      );
      return;
    }
    await _persist(next);
  }

  /// True when [url] is a valid `https` endpoint with a non-empty host.
  ///
  /// Mirrors the cloud rule in [BackendConfig.isValid] so the form blocks
  /// cleartext before persisting (the saved config would be rejected anyway).
  bool _isHttpsEndpoint(String? url) {
    if (url == null || url.trim().isEmpty) return false;
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty;
  }

  Future<void> _persist(BackendConfig config) async {
    if (!config.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_invalidMessage(config.choice)),
        ),
      );
      return;
    }
    await ref.read(backendConfigProvider.notifier).setConfig(config);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved: ${_label(config.choice)}.')),
      );
    }
  }

  String _invalidMessage(BackendChoice choice) {
    switch (choice) {
      case BackendChoice.onDevice:
        return 'A model name is required.';
      case BackendChoice.selfHosted:
        return 'Enter your endpoint URL.';
      case BackendChoice.cloud:
        return 'Enter both an endpoint URL and your API key.';
    }
  }

  void _startDownload() {
    setState(() {
      _downloadProgress = 0;
      _downloadError = null;
    });
    final runtime = ref.read(gemmaRuntimeProvider);
    _downloadSub?.cancel();
    // hfToken is intentionally null — never hardcode a token. Gated models
    // require the user to supply one (a future field); ungated models need none.
    _downloadSub = runtime
        .downloadModel(url: _modelUrl.text.trim())
        .listen(
      (p) {
        if (mounted) setState(() => _downloadProgress = p);
      },
      onError: (Object e) {
        if (mounted) {
          setState(() {
            _downloadError = '$e';
            _downloadProgress = null;
          });
        }
      },
      onDone: () {
        if (mounted) setState(() => _downloadProgress = null);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(backendConfigProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('AI backend', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(
                        'Choose where reflections are generated. On-device keeps '
                        'everything on your phone.',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.outline),
                      ),
                      const SizedBox(height: 16),

                      // --- On-device (default / hero) ---
                      _BackendCard(
                        title: 'On-device',
                        subtitle:
                            'Private. Runs on your phone. Nothing leaves the '
                            'device. (Recommended)',
                        selected: config.choice == BackendChoice.onDevice,
                        onSelect: () => _select(BackendChoice.onDevice),
                        child: _onDeviceBody(theme),
                      ),

                      // --- Self-hosted ---
                      _BackendCard(
                        title: 'Self-hosted',
                        subtitle:
                            'Your own OpenAI-compatible endpoint (Ollama, LM '
                            'Studio, vLLM). Stays on your infrastructure.',
                        selected: config.choice == BackendChoice.selfHosted,
                        onSelect: () => _select(BackendChoice.selfHosted),
                        child: TextField(
                          controller: _endpoint,
                          decoration: const InputDecoration(
                            labelText: 'Endpoint URL',
                            hintText: 'http://localhost:11434/v1',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),

                      // --- Cloud (gated) ---
                      _BackendCard(
                        title: 'Cloud',
                        subtitle:
                            'A frontier API with your own key. This is the only '
                            'option that sends data off your device.',
                        selected: config.choice == BackendChoice.cloud,
                        onSelect: () => _select(BackendChoice.cloud),
                        child: _cloudBody(theme),
                      ),

                      // --- Legal (full disclaimer, reviewable on request) ---
                      const SizedBox(height: 8),
                      Text('About', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Card(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            kLegalDisclaimer,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const DisclaimerFooter(),
          ],
        ),
      ),
    );
  }

  Widget _onDeviceBody(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _modelName,
          decoration: const InputDecoration(
            labelText: 'Model name',
            hintText: 'gemma',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _modelUrl,
          decoration: const InputDecoration(
            labelText: 'Model download URL',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        if (_downloadProgress != null) ...[
          LinearProgressIndicator(value: _downloadProgress! / 100.0),
          const SizedBox(height: 4),
          Text('Downloading… $_downloadProgress%',
              style: theme.textTheme.bodySmall),
        ] else
          OutlinedButton.icon(
            onPressed: _startDownload,
            icon: const Icon(Icons.download),
            label: const Text('Download model'),
          ),
        if (_downloadError != null) ...[
          const SizedBox(height: 8),
          Text(
            'Download failed: $_downloadError',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }

  Widget _cloudBody(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _endpoint,
          decoration: const InputDecoration(
            labelText: 'Endpoint URL',
            hintText: 'https://api.example.com/v1',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _apiKey,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'API key',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        // Prominent off-device disclosure + explicit per-use consent gate.
        Card(
          color: theme.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.cloud_upload_outlined,
                        color: theme.colorScheme.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'This sends data off your device',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'When you generate a reflection with the cloud backend, your '
                  'locally-computed numbers are sent to the endpoint above '
                  'using your API key. That payload includes: sleep timing and '
                  'regularity, circadian timing, steps, heart-rate variability, '
                  'resting heart rate, your rolling baseline (average and '
                  'spread), recent trends with their dates, and your mood '
                  'scores, dates, and any notes you have logged. You will also '
                  'be asked to confirm each time before anything is sent — no '
                  'data leaves your device until you do.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _cloudConsent,
                  onChanged: (v) =>
                      setState(() => _cloudConsent = v ?? false),
                  title: Text(
                    'I understand and consent to sending my data to this '
                    'endpoint.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _cloudConsent
              ? () => _select(BackendChoice.cloud)
              : null,
          child: const Text('Use cloud backend'),
        ),
      ],
    );
  }

  String _label(BackendChoice c) {
    switch (c) {
      case BackendChoice.onDevice:
        return 'On-device';
      case BackendChoice.selfHosted:
        return 'Self-hosted';
      case BackendChoice.cloud:
        return 'Cloud';
    }
  }
}

class _BackendCard extends StatelessWidget {
  const _BackendCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onSelect,
    required this.child,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onSelect;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: onSelect,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outline,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.outline),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
