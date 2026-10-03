import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/auth_session.dart';

/// Persists the auth session between app launches.
abstract interface class TokenStorage {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage({FlutterSecureStorage? storage, this._key = 'auth_session'})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final String _key;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> delete() => _storage.delete(key: _key);
}

class InMemoryTokenStorage implements TokenStorage {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;

  @override
  Future<void> delete() async => _value = null;
}

/// Holds the current session in memory and mirrors it to [TokenStorage].
/// The API client reads tokens from here; the auth controller listens to
/// [changes] so a failed token refresh logs the user out everywhere.
class SessionStore {
  SessionStore(this._storage);

  final TokenStorage _storage;
  final _changes = StreamController<AuthSession?>.broadcast();
  AuthSession? _current;

  AuthSession? get current => _current;
  Stream<AuthSession?> get changes => _changes.stream;

  Future<AuthSession?> load() async {
    final raw = await _storage.read();
    if (raw == null) return null;
    try {
      _current = AuthSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      await _storage.delete(); // corrupt or from an older app version
      _current = null;
    }
    return _current;
  }

  Future<void> save(AuthSession session) async {
    _current = session;
    await _storage.write(jsonEncode(session.toJson()));
    _changes.add(session);
  }

  Future<void> clear() async {
    _current = null;
    await _storage.delete();
    _changes.add(null);
  }

  void dispose() => _changes.close();
}
