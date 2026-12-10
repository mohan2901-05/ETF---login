import 'package:etf_loans/core/network/network_service.dart';

/// Serializes provider token rotation and registration across borrower sessions.
class PushRegistrationSync {
  PushRegistrationSync({
    required this.network,
    required this.readToken,
    required this.deleteToken,
    required this.readBindingMarker,
    required this.writeBindingMarker,
  });

  static const _endpoint = '/api/borrower/push-device';
  final NetworkService network;
  final Future<String?> Function() readToken;
  final Future<void> Function() deleteToken;
  final Future<bool> Function() readBindingMarker;
  final Future<void> Function(bool) writeBindingMarker;

  Future<void> _pending = Future.value();
  String? _desiredSession;
  String? _session;
  String? _syncedToken;
  String? _generation;
  bool _initialized = false;

  Future<void> sessionChanged(String? session) {
    _desiredSession = session;
    return refresh();
  }

  Future<void> refresh({bool force = false}) {
    _pending = _pending.then((_) async {
      try {
        await _sync(force: force);
      } catch (_) {
        // Push remains optional. A future session, foreground or token event can retry.
      }
    });
    return _pending;
  }

  Future<void> _sync({required bool force}) async {
    final desired = _desiredSession;
    if (!_initialized || _session != desired) {
      await _removeBinding();
      _session = desired;
      _initialized = true;
    }
    if (desired == null || desired != _desiredSession) return;

    final token = await readToken();
    if (token == null) {
      if (_syncedToken != null) await _removeBinding();
      return;
    }
    if (desired != _desiredSession || (!force && token == _syncedToken)) {
      return;
    }

    // Persist before submitting because the server may process a timed-out PUT.
    await writeBindingMarker(true);
    final current = await network.get(_endpoint, authToken: desired);
    if (desired != _desiredSession) return;
    final binding = current['data'] as Map<String, dynamic>;
    final registered = await network.put(
      _endpoint,
      authToken: desired,
      body: {'token': token, 'generation': binding['generation']},
    );
    final data = registered['data'] as Map<String, dynamic>;
    _generation = data['generation'] as String;
    _syncedToken = token;
  }

  Future<void> _removeBinding() async {
    final session = _session;
    final generation = _generation;
    if (session != null && generation != null) {
      try {
        await network.delete(
          '$_endpoint?generation=${Uri.encodeQueryComponent(generation)}',
          authToken: session,
        );
      } catch (_) {
        // Logout may already have revoked the session or the API may be offline.
      }
    }
    if (await readBindingMarker()) {
      // Keep the marker on failure so a different account cannot reuse the token.
      await deleteToken();
      await writeBindingMarker(false);
    }
    _syncedToken = null;
    _generation = null;
  }
}
