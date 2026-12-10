import 'api_constants.dart';

void validateDeploymentConfiguration({
  required bool release,
  Uri? webOrigin,
  String environment = const String.fromEnvironment('ETF_ENV'),
  String apiBaseUrl = Constants.baseUrl,
  bool mockAuth = const bool.fromEnvironment('USE_MOCK_AUTH'),
  bool syntheticAcceptance = const bool.fromEnvironment(
    'SYNTHETIC_LOAN_ACCEPTANCE',
  ),
  bool syntheticServicing = const bool.fromEnvironment(
    'SYNTHETIC_LOAN_SERVICING',
  ),
  bool syntheticPayments = const bool.fromEnvironment('SYNTHETIC_PAYMENTS'),
}) {
  const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
  final hostedWeb = webOrigin != null && !localHosts.contains(webOrigin.host);
  final hosted = environment == 'production' || environment == 'qa';
  if (!hosted && !(release && (webOrigin == null || hostedWeb))) return;

  final api = Uri.tryParse(apiBaseUrl);
  if (!hosted ||
      (release && webOrigin == null && environment != 'production') ||
      (webOrigin != null && webOrigin.scheme != 'https') ||
      api == null ||
      api.scheme != 'https' ||
      api.host.isEmpty ||
      localHosts.contains(api.host) ||
      api.authority.contains('@') ||
      api.path.isNotEmpty ||
      api.hasQuery ||
      api.hasFragment ||
      api.port > 65535 ||
      mockAuth ||
      syntheticAcceptance ||
      syntheticServicing ||
      syntheticPayments) {
    throw StateError('Invalid hosted ETF deployment configuration.');
  }
}
