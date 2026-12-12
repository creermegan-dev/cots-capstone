import 'dart:convert';

import 'package:cots_monitor/core/secure_supabase_local_storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = SecureSupabaseLocalStorage();
  const secure = FlutterSecureStorage();
  const sessionKey = 'cots_monitor.supabase.session.v1';
  Session session(
      {String user = 'synthetic-user',
      String sid = 'synthetic-session',
      String suffix = ''}) {
    final claims = base64Url
        .encode(utf8.encode(jsonEncode({'sub': user, 'session_id': sid})));
    return Session(
        accessToken: 'header.$claims.signature$suffix',
        refreshToken: 'synthetic-test-refresh',
        tokenType: 'bearer',
        user: User(
            id: user,
            appMetadata: {},
            userMetadata: {},
            aud: 'authenticated',
            createdAt: '2026-12-10T00:00:00Z'));
  }

  String serialized(Session s) => jsonEncode(s.toJson());

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await SecureSupabaseLocalStorage.restrict();
  });

  test('unclassified and restricted sessions never reach disk', () async {
    await storage.persistSession(serialized(session()));
    expect(await secure.read(key: sessionKey), isNull);
    expect(await storage.hasAccessToken(), isFalse);
    await SecureSupabaseLocalStorage.restrict();
    await storage.persistSession(serialized(session(suffix: 'refresh')));
    expect(await secure.read(key: sessionKey), isNull);
  });

  test('authorized Remember Me session restores across initialization',
      () async {
    final s = session();
    await storage.persistSession(serialized(s));
    await SecureSupabaseLocalStorage.authorize(s);
    await storage.initialize();
    expect(await storage.accessToken(), serialized(s));
  });

  test('Remember Me off clears an authorized session at next startup',
      () async {
    await SecureSupabaseLocalStorage.setRememberSession(false);
    await SecureSupabaseLocalStorage.authorize(session());
    expect(await storage.hasAccessToken(), isTrue);
    await storage.initialize();
    expect(await storage.accessToken(), isNull);
    expect(await SecureSupabaseLocalStorage.rememberSession(), isFalse);
  });

  test('refresh persists only for the same authorized user and session',
      () async {
    await SecureSupabaseLocalStorage.authorize(session());
    final refreshed = serialized(session(suffix: 'refreshed'));
    await storage.persistSession(refreshed);
    expect(await storage.accessToken(), refreshed);
    await storage.persistSession(serialized(session(sid: 'new-session')));
    expect(await storage.accessToken(), isNull);
    expect(await secure.read(key: sessionKey), isNull);
  });

  test('account switching cannot reuse earlier persistence authorization',
      () async {
    await SecureSupabaseLocalStorage.authorize(session());
    await storage.persistSession(serialized(session(user: 'other-user')));
    expect(await secure.read(key: sessionKey), isNull);
    expect(await storage.accessToken(), isNull);
  });

  test('queued writes cannot resurrect a signed-out/restricted session',
      () async {
    await SecureSupabaseLocalStorage.authorize(session());
    final writing =
        storage.persistSession(serialized(session(suffix: 'queued')));
    final clearing = SecureSupabaseLocalStorage.restrict();
    await Future.wait([writing, clearing]);
    expect(await secure.read(key: sessionKey), isNull);
    expect(await storage.accessToken(), isNull);
  });

  test('legacy or malformed persisted sessions require a fresh sign-in',
      () async {
    await secure.write(key: sessionKey, value: serialized(session()));
    await storage.initialize();
    expect(await secure.read(key: sessionKey), isNull);
    await storage.persistSession('malformed');
    expect(await storage.accessToken(), isNull);
  });
}
