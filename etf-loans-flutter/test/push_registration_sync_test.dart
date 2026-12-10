import 'dart:async';
import 'dart:convert';

import 'package:etf_loans/core/network/network_service.dart';
import 'package:etf_loans/core/services/push_registration_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('registers and refreshes for the authenticated session', () async {
    final fixture = _Fixture();
    await fixture.sync.sessionChanged('borrower-a');
    await fixture.sync.refresh();
    fixture.token = 'refreshed-token';
    await fixture.sync.refresh();

    expect(fixture.events, [
      'GET borrower-a',
      'PUT borrower-a initial-token',
      'GET borrower-a',
      'PUT borrower-a refreshed-token',
    ]);
    expect(fixture.marker, isTrue);
  });

  test(
    'waits for in-flight registration and rotates on account switch',
    () async {
      final fixture = _Fixture();
      final arrived = Completer<void>();
      final release = Completer<void>();
      fixture.beforeRespond = (request) async {
        if (request.method == 'PUT' &&
            request.headers['authorization'] == 'Bearer borrower-a') {
          arrived.complete();
          await release.future;
        }
      };
      final old = fixture.sync.sessionChanged('borrower-a');
      await arrived.future;
      final next = fixture.sync.sessionChanged('borrower-b');
      release.complete();
      await Future.wait([old, next]);

      expect(fixture.events, [
        'GET borrower-a',
        'PUT borrower-a initial-token',
        'DELETE borrower-a',
        'rotate',
        'GET borrower-b',
        'PUT borrower-b rotated-token',
      ]);
    },
  );

  test(
    'does not register for another account until rotation succeeds',
    () async {
      final fixture = _Fixture();
      await fixture.sync.sessionChanged('borrower-a');
      fixture.failRotation = true;
      await fixture.sync.sessionChanged('borrower-b');
      expect(fixture.events, isNot(contains('GET borrower-b')));
      expect(fixture.marker, isTrue);
      fixture.failRotation = false;
      await fixture.sync.refresh();
      expect(fixture.events.last, 'PUT borrower-b rotated-token');
    },
  );

  test('recovers a prior binding on restart and clears it on logout', () async {
    final fixture = _Fixture()..marker = true;
    await fixture.sync.sessionChanged('borrower-restored');
    expect(fixture.events.first, 'rotate');
    expect(fixture.events.last, 'PUT borrower-restored rotated-token');
    await fixture.sync.sessionChanged(null);
    expect(fixture.events.sublist(fixture.events.length - 2), [
      'DELETE borrower-restored',
      'rotate',
    ]);
    expect(fixture.marker, isFalse);
  });
}

class _Fixture {
  late final sync = PushRegistrationSync(
    network: NetworkService(client: MockClient(_request)),
    readToken: () async => token,
    deleteToken: () async {
      events.add('rotate');
      if (failRotation) throw StateError('Provider unavailable');
      token = 'rotated-token';
    },
    readBindingMarker: () async => marker,
    writeBindingMarker: (value) async => marker = value,
  );

  final events = <String>[];
  final _generation = <String, String>{};
  String? token = 'initial-token';
  bool marker = false;
  bool failRotation = false;
  Future<void> Function(http.Request)? beforeRespond;

  Future<http.Response> _request(http.Request request) async {
    final owner = request.headers['authorization']!.substring('Bearer '.length);
    final method = request.method;
    if (method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      events.add('PUT $owner ${body['token']}');
      expect(body['generation'], _generation[owner]);
      _generation[owner] = 'generation-$owner';
    } else {
      events.add('$method $owner');
    }
    await beforeRespond?.call(request);
    if (method == 'DELETE') {
      expect(request.url.queryParameters['generation'], _generation[owner]);
      _generation.remove(owner);
      return http.Response('', 204);
    }
    return http.Response(jsonEncode({'generation': _generation[owner]}), 200);
  }
}
