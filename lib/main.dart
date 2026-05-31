// App entry point.
//
// Wraps the app in a Riverpod [ProviderScope] and routes on first frame:
// reads consent (storage-backed) and shows OnboardingScreen until the user has
// affirmatively consented, then the DashboardScreen. No health data is touched
// before consent resolves to true (the providers that read health data are only
// watched from the dashboard tree).
//
// To enable encrypted-at-rest persistence when device tooling lands, override
// `appStorageProvider` with `SecureAppStorage()` in the ProviderScope below.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/storage/secure_app_storage.dart';
import 'package:wellbeing_companion/ui/dashboard_screen.dart';
import 'package:wellbeing_companion/ui/onboarding_screen.dart';

void main() {
  // Encrypted-at-rest persistence (Keychain/Keystore) is the real-app default —
  // the FTC Health Breach Rule local-first requirement (MVP-SPEC.md §5). Tests
  // override appStorageProvider with InMemoryAppStorage.
  runApp(
    ProviderScope(
      overrides: [
        appStorageProvider.overrideWithValue(SecureAppStorage()),
      ],
      child: const WellbeingApp(),
    ),
  );
}

/// Root application widget. Builds the theme and the consent-gated home.
class WellbeingApp extends StatelessWidget {
  const WellbeingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Wellbeing Companion',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4C7A6B)),
        useMaterial3: true,
      ),
      home: const _Root(),
    );
  }
}

/// Routes between onboarding and the dashboard based on persisted consent.
class _Root extends ConsumerWidget {
  const _Root();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final consent = ref.watch(consentProvider);
    return consent.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => _ConsentError(
        onRetry: () => ref.invalidate(consentProvider),
      ),
      data: (consented) =>
          consented ? const DashboardScreen() : const OnboardingScreen(),
    );
  }
}

/// Shown when reading persisted consent fails (e.g. a Keychain/Keystore read
/// throws a PlatformException on a real device). The safe default for consent
/// is false, so the worst case is the user re-affirms via onboarding — but this
/// screen keeps the app recoverable rather than a dead end. The raw exception is
/// never surfaced; only a friendly message and a working retry.
class _ConsentError extends StatelessWidget {
  const _ConsentError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.refresh,
                    size: 48,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    "We couldn't load your settings just now. Please try again.",
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
