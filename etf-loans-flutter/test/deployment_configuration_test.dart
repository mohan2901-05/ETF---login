import 'package:etf_loans/core/constants/deployment_configuration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const api = 'https://api.example.invalid';

  test('production accepts an explicit HTTPS API and HTTPS web origin', () {
    validateDeploymentConfiguration(
      release: true,
      environment: 'production',
      apiBaseUrl: api,
      webOrigin: Uri.parse('https://app.example.invalid'),
      mockAuth: false,
      syntheticAcceptance: false,
      syntheticServicing: false,
      syntheticPayments: false,
    );
  });

  test('production rejects cleartext, loopback and malformed API origins', () {
    for (final invalid in [
      'http://api.example.invalid',
      'https://127.0.0.1:8080',
      'https://user@api.example.invalid',
      'https://api.example.invalid/api',
    ]) {
      expect(
        () => validateDeploymentConfiguration(
          release: true,
          environment: 'production',
          apiBaseUrl: invalid,
          mockAuth: false,
          syntheticAcceptance: false,
          syntheticServicing: false,
          syntheticPayments: false,
        ),
        throwsStateError,
      );
    }
  });

  test('public web release requires an explicit environment and HTTPS', () {
    expect(
      () => validateDeploymentConfiguration(
        release: true,
        webOrigin: Uri.parse('https://app.example.invalid'),
        environment: 'local',
        apiBaseUrl: api,
        mockAuth: false,
        syntheticAcceptance: false,
        syntheticServicing: false,
        syntheticPayments: false,
      ),
      throwsStateError,
    );
    expect(
      () => validateDeploymentConfiguration(
        release: true,
        environment: 'qa',
        apiBaseUrl: api,
        webOrigin: Uri.parse('http://app.example.invalid'),
        mockAuth: false,
        syntheticAcceptance: false,
        syntheticServicing: false,
        syntheticPayments: false,
      ),
      throwsStateError,
    );
  });

  test('production rejects mock and raw synthetic flags', () {
    for (var flag = 0; flag < 4; flag++) {
      expect(
        () => validateDeploymentConfiguration(
          release: true,
          environment: 'production',
          apiBaseUrl: api,
          mockAuth: flag == 0,
          syntheticAcceptance: flag == 1,
          syntheticServicing: flag == 2,
          syntheticPayments: flag == 3,
        ),
        throwsStateError,
      );
    }
  });

  test('Android debug QA and the loopback web release keep fixture access', () {
    validateDeploymentConfiguration(
      release: false,
      environment: 'local',
      apiBaseUrl: 'http://127.0.0.1:8080',
      mockAuth: false,
      syntheticAcceptance: true,
      syntheticServicing: true,
      syntheticPayments: true,
    );
    validateDeploymentConfiguration(
      release: true,
      environment: 'local',
      webOrigin: Uri.parse('http://127.0.0.1:7369'),
      apiBaseUrl: 'http://127.0.0.1:7369',
      mockAuth: false,
      syntheticAcceptance: true,
      syntheticServicing: true,
      syntheticPayments: true,
    );
  });
}
