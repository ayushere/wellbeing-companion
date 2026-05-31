// Drives BackendConfigNotifier directly through a ProviderContainer with
// appStorageProvider overridden by an InMemoryAppStorage, pinning three
// behaviors:
//
//  1. The default is the on-device hero backend ('gemma', no network).
//  2. setConfig persists to storage AND updates state synchronously after the
//     write.
//  3. The last-writer-wins guard: an explicit setConfig that lands BEFORE the
//     background _hydrate() finishes is NOT clobbered by the persisted value.
//
// All deterministic — InMemoryAppStorage resolves its futures on microtasks, so
// the synchronous _userSet flag is guaranteed set before _hydrate resumes.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';
import 'package:wellbeing_companion/state/app_state.dart';
import 'package:wellbeing_companion/storage/app_storage.dart';
import 'package:wellbeing_companion/storage/in_memory_app_storage.dart';

void main() {
  late AppStorage storage;

  ProviderContainer makeContainer() {
    final container = ProviderContainer(
      overrides: [appStorageProvider.overrideWithValue(storage)],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    storage = InMemoryAppStorage();
  });

  group('BackendConfigNotifier', () {
    test('defaults to the on-device hero backend (gemma)', () {
      final container = makeContainer();

      // Read synchronously: the background hydrate has not resolved yet, and
      // with empty storage it would be a no-op anyway.
      final config = container.read(backendConfigProvider);
      expect(config.choice, BackendChoice.onDevice);
      expect(config.modelName, 'gemma');
      expect(config.sendsDataOffDevice, isFalse);
    });

    test('stays on the default after hydrate when storage is empty', () async {
      final container = makeContainer();
      container.read(backendConfigProvider); // trigger build + hydrate

      // Let the fire-and-forget hydrate run to completion.
      await Future<void>.delayed(Duration.zero);

      final config = container.read(backendConfigProvider);
      expect(config.choice, BackendChoice.onDevice);
      expect(config.modelName, 'gemma');
    });

    test('setConfig persists to storage and updates state', () async {
      final container = makeContainer();
      const cloud = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'secret-key',
        modelName: 'frontier-1',
      );

      await container.read(backendConfigProvider.notifier).setConfig(cloud);

      // State updated...
      expect(container.read(backendConfigProvider), cloud);
      // ...and persisted to the storage layer.
      expect(await storage.readBackendConfig(), cloud);
    });

    test(
        'last-writer guard: a setConfig before hydrate completes is not '
        'clobbered by the persisted value', () async {
      // Pre-seed storage with a DIFFERENT config so a clobber would be visible.
      const persisted = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'persisted-key',
        modelName: 'persisted-model',
      );
      await storage.writeBackendConfig(persisted);

      final container = makeContainer();

      // Reading the notifier runs build(), which kicks off the async _hydrate
      // (suspended on storage.readBackendConfig()). The default is in place.
      final notifier = container.read(backendConfigProvider.notifier);

      // Synchronously — before the hydrate continuation can run — the user
      // makes an explicit choice. setConfig sets _userSet = true immediately.
      const userChoice = BackendConfig(
        choice: BackendChoice.selfHosted,
        endpointUrl: 'http://localhost:11434',
        modelName: 'llama-local',
      );
      final write = notifier.setConfig(userChoice);

      // Drain microtasks: both setConfig's write and the hydrate's read resolve.
      await write;
      await Future<void>.delayed(Duration.zero);

      // The user's choice wins — the persisted value did NOT clobber it.
      final config = container.read(backendConfigProvider);
      expect(config, userChoice);
      expect(config, isNot(persisted));
    });
  });
}
