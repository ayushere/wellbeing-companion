// Security-focused tests for BackendConfig transport rules.
//
// Two invariants underpin the app's legal posture (MVP-SPEC.md §3, §5, §A9,
// FTC Health Breach Rule):
//  1. The cloud path must NOT accept a cleartext endpoint. The cloud request
//     carries the Bearer API key plus all health-derived prompt content, so an
//     http endpoint would expose both off-device — isValid must reject it.
//  2. sendsDataOffDevice must flag every transport that can carry data to a host
//     the user does not control. That includes a REMOTE self-hosted endpoint,
//     not just cloud. A loopback/private self-hosted box stays on-device.

import 'package:flutter_test/flutter_test.dart';

import 'package:wellbeing_companion/domain/backend_choice.dart';

void main() {
  group('BackendConfig.isValid — cloud requires https', () {
    test('cloud + http endpoint is invalid (cleartext rejected)', () {
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'http://api.example.com/v1',
        apiKey: 'sk-user-key',
        modelName: 'gpt-4o-mini',
      );
      expect(config.isValid, isFalse);
    });

    test('cloud + https endpoint with key + model is valid', () {
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'sk-user-key',
        modelName: 'gpt-4o-mini',
      );
      expect(config.isValid, isTrue);
    });

    test('cloud + https but missing apiKey is invalid', () {
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        modelName: 'gpt-4o-mini',
      );
      expect(config.isValid, isFalse);
    });

    test('cloud + non-http(s) scheme is invalid', () {
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'ftp://api.example.com/v1',
        apiKey: 'sk-user-key',
        modelName: 'gpt-4o-mini',
      );
      expect(config.isValid, isFalse);
    });

    test('cloud + bare https:// with no host is invalid', () {
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://',
        apiKey: 'sk-user-key',
        modelName: 'gpt-4o-mini',
      );
      expect(config.isValid, isFalse);
    });

    test('self-hosted still accepts cleartext http (loopback use)', () {
      const config = BackendConfig(
        choice: BackendChoice.selfHosted,
        endpointUrl: 'http://localhost:11434/v1',
        modelName: 'llama3',
      );
      expect(config.isValid, isTrue);
    });

    test('on-device is always valid with a model name', () {
      const config = BackendConfig.onDevice(modelName: 'gemma');
      expect(config.isValid, isTrue);
    });
  });

  group('BackendConfig.sendsDataOffDevice — remote detection', () {
    test('on-device never sends data off device', () {
      const config = BackendConfig.onDevice(modelName: 'gemma');
      expect(config.sendsDataOffDevice, isFalse);
    });

    test('cloud always sends data off device', () {
      const config = BackendConfig(
        choice: BackendChoice.cloud,
        endpointUrl: 'https://api.example.com/v1',
        apiKey: 'sk-user-key',
        modelName: 'gpt-4o-mini',
      );
      expect(config.sendsDataOffDevice, isTrue);
    });

    test('self-hosted localhost stays on device', () {
      const config = BackendConfig(
        choice: BackendChoice.selfHosted,
        endpointUrl: 'http://localhost:11434/v1',
        modelName: 'llama3',
      );
      expect(config.sendsDataOffDevice, isFalse);
    });

    test('self-hosted remote host sends data off device', () {
      const config = BackendConfig(
        choice: BackendChoice.selfHosted,
        endpointUrl: 'https://my.remote.host/v1',
        modelName: 'llama3',
      );
      expect(config.sendsDataOffDevice, isTrue);
    });

    test('self-hosted private/loopback hosts stay on device', () {
      const localUrls = <String>[
        'http://127.0.0.1:11434/v1',
        'http://[::1]:11434/v1',
        'http://0.0.0.0:11434/v1',
        'http://my-nas.local:11434/v1',
        'http://10.0.0.5:11434/v1',
        'http://192.168.1.20:11434/v1',
        'http://172.16.4.4:11434/v1',
        'http://172.31.255.255:11434/v1',
      ];
      for (final url in localUrls) {
        final config = BackendConfig(
          choice: BackendChoice.selfHosted,
          endpointUrl: url,
          modelName: 'llama3',
        );
        expect(config.sendsDataOffDevice, isFalse, reason: 'should be local: $url');
      }
    });

    test('self-hosted public IP and 172.x outside /12 send data off device', () {
      const remoteUrls = <String>[
        'http://8.8.8.8:11434/v1',
        'http://172.15.0.1:11434/v1', // just below the 172.16/12 range
        'http://172.32.0.1:11434/v1', // just above the 172.16/12 range
      ];
      for (final url in remoteUrls) {
        final config = BackendConfig(
          choice: BackendChoice.selfHosted,
          endpointUrl: url,
          modelName: 'llama3',
        );
        expect(config.sendsDataOffDevice, isTrue, reason: 'should be remote: $url');
      }
    });

    test('self-hosted null/unparseable endpoint is treated as off device', () {
      const nullEndpoint = BackendConfig(
        choice: BackendChoice.selfHosted,
        modelName: 'llama3',
      );
      expect(nullEndpoint.sendsDataOffDevice, isTrue);

      const garbled = BackendConfig(
        choice: BackendChoice.selfHosted,
        endpointUrl: ':::not a url:::',
        modelName: 'llama3',
      );
      expect(garbled.sendsDataOffDevice, isTrue);
    });
  });
}
