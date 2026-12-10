import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract final class BorrowerSession {
  static const tokenKey = 'accessToken';
  static const _storage = FlutterSecureStorage();
  static Future<void>? _pendingWrite;
  static void Function(String?)? onChanged;

  static Future<String?> read() async {
    final pending = _pendingWrite;
    if (pending != null) await pending;
    return _storage.read(key: tokenKey);
  }

  static Future<void> save(String token) => _write(() async {
    await _storage.write(key: tokenKey, value: token);
    onChanged?.call(token);
  });

  static Future<void> clearIfCurrent(String token) => _write(() async {
    if (await _storage.read(key: tokenKey) == token) {
      await _storage.delete(key: tokenKey);
      onChanged?.call(null);
    }
  });

  // A stale 401 must not clear a token issued by a newer sign-in.
  static Future<void> _write(Future<void> Function() operation) {
    final pending = _pendingWrite;
    final next = pending == null
        ? Future.sync(operation)
        : pending.then((_) => operation());
    late final Future<void> completion;
    completion = next
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(_pendingWrite, completion)) _pendingWrite = null;
        });
    _pendingWrite = completion;
    return next;
  }
}
