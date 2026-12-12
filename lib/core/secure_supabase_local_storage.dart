import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// New/unclassified sessions stay in memory. Only a trusted session whose
/// authoritative account status and profile were accepted may reach storage.
/// Remember Me still controls restoration of normal, authorized sessions.
final class SecureSupabaseLocalStorage extends LocalStorage {
  const SecureSupabaseLocalStorage();

  static const _sessionKey = 'cots_monitor.supabase.session.v1';
  static const _approvalKey = 'cots_monitor.supabase.approved_session.v2';
  static const _rememberKey = 'cots_monitor.remember_session.v1';
  static const _sessionOnly = 'session_only';
  static const _storage = FlutterSecureStorage();
  static String? _authorized;
  static String? _pending;
  static int _generation = 0;
  static Future<void> _queue = Future<void>.value();

  static Future<void> _serialize(Future<void> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.catchError((Object _) {});
    return next;
  }

  // This parsing routes local persistence only; it is never authentication or
  // completion evidence. Supabase validates the signed token on the server.
  static String? _identity(String serialized) {
    try {
      final json = jsonDecode(serialized) as Map<String, dynamic>;
      final token = json['access_token'] as String;
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final claims = jsonDecode(
              utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
          as Map<String, dynamic>;
      final user = (json['user'] as Map<String, dynamic>)['id'];
      final sid = claims['session_id'];
      if (user is! String ||
          user != claims['sub'] ||
          sid is! String ||
          sid.isEmpty) {
        return null;
      }
      return jsonEncode([user, sid]);
    } catch (_) {
      return null;
    }
  }

  static Future<void> setRememberSession(bool remember) =>
      _serialize(() => remember
          ? _storage.delete(key: _rememberKey)
          : _storage.write(key: _rememberKey, value: _sessionOnly));

  static Future<bool> rememberSession() async {
    try {
      return await _storage.read(key: _rememberKey) != _sessionOnly;
    } catch (_) {
      return false;
    }
  }

  /// Invalidate synchronously, then serialize deletion after any earlier write.
  static Future<void> restrict() {
    ++_generation;
    _authorized = null;
    _pending = null;
    return _serialize(() async {
      await _storage.delete(key: _sessionKey);
      await _storage.delete(key: _approvalKey);
    });
  }

  static Future<void> authorize(Session session) {
    final serialized = jsonEncode(session.toJson());
    final identity = _identity(serialized);
    if (identity == null) return restrict();
    final generation = _generation;
    _authorized = identity;
    return _serialize(() async {
      if (generation != _generation || _authorized != identity) return;
      final pending = _pending;
      final value = pending != null && _identity(pending) == identity
          ? pending
          : serialized;
      await _storage.write(key: _sessionKey, value: value);
      if (generation != _generation) return;
      await _storage.write(key: _approvalKey, value: identity);
    });
  }

  @override
  Future<void> initialize() async {
    ++_generation;
    _pending = null;
    _authorized = null;
    if (!await rememberSession()) {
      await restrict();
      return;
    }
    // Legacy sessions have no approval marker and require one fresh sign-in.
    final stored = await _storage.read(key: _sessionKey);
    final approved = await _storage.read(key: _approvalKey);
    if (stored == null || approved == null || _identity(stored) != approved) {
      await restrict();
    } else {
      _authorized = approved;
    }
  }

  @override
  Future<String?> accessToken() async =>
      _authorized == null ? null : _storage.read(key: _sessionKey);

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<void> persistSession(String persistSessionString) {
    final identity = _identity(persistSessionString);
    if (identity == null || identity != _authorized) {
      _pending = persistSessionString;
      // Account switching must not leave an earlier authorized session saved.
      ++_generation;
      _authorized = null;
      return _serialize(() async {
        await _storage.delete(key: _sessionKey);
        await _storage.delete(key: _approvalKey);
      });
    }
    _pending = persistSessionString;
    final generation = _generation;
    return _serialize(() async {
      if (generation != _generation || identity != _authorized) return;
      await _storage.write(key: _sessionKey, value: persistSessionString);
    });
  }

  @override
  Future<void> removePersistedSession() => restrict();
}
