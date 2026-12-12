import 'dart:async';
import 'dart:convert';

import 'package:cots_monitor/services/password_recovery_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late List<Map<String, dynamic>> calls;
  late SupabaseClient client;
  late PasswordRecoveryService service;
  var badCode = false, expired = false, incomplete = false;
  var rejectPassword = false, auditPending = false, uncertain = false;
  var transportFailure = false, malformedRequest = false;
  Completer<void>? pending;
  final receipt = List.filled(43, 'r').join();
  setUp(() {
    calls = [];
    badCode = expired =
        incomplete = rejectPassword = auditPending = uncertain = false;
    transportFailure = malformedRequest = false;
    pending = null;
    client = SupabaseClient(
        'https://recovery.example.invalid', 'fixture-public-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
      // Every action goes to the recovery protocol, never signup, shared Auth,
      // direct password updates, device trust, or either legacy logging RPC.
      expect(request.url.path, '/functions/v1/password-recovery');
      expect(request.method, 'POST');
      final body = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      calls.add(body);
      Map<String, dynamic> result;
      var status = 200;
      switch (body['action']) {
        case 'request':
          result = malformedRequest ? {} : {'receipt': receipt};
        case 'verify':
          if (badCode) {
            status = 403;
            result = {'code': 'recovery_unavailable'};
          } else {
            result = {
              'expires_at': DateTime.now()
                  .add(Duration(seconds: expired ? -60 : 600))
                  .toUtc()
                  .toIso8601String(),
              if (!incomplete) 'proof': 'fixture-opaque-proof'
            };
          }
        case 'complete':
          if (pending != null) await pending!.future;
          if (transportFailure) {
            throw http.ClientException('fixture transport interruption');
          }
          if (uncertain) {
            status = 409;
            result = {'code': 'recovery_uncertain'};
          } else if (rejectPassword) {
            status = 422;
            result = {'code': 'weak_password'};
          } else {
            result = {'password_changed': true, 'audit_pending': auditPending};
          }
        case 'status':
          result = {'password_changed': !uncertain, 'pending': uncertain};
        case 'cancel':
          result = {'cancelled': true};
        default:
          throw StateError('Unexpected protocol action');
      }
      return http.Response(jsonEncode(result), status,
          headers: {'content-type': 'application/json'});
    }));
    service = PasswordRecoveryService(client: client);
  });
  tearDown(() => service.dispose());
  Future<void> verified() async {
    await service.sendCode('diver@example.invalid');
    await service.verifyCode('diver@example.invalid', '123 456');
  }

  test('request trims email and never signs in, signs up or trusts a device',
      () async {
    await service.sendCode(' diver@example.invalid ');
    expect(
        calls.single, {'action': 'request', 'email': 'diver@example.invalid'});
    expect(service.canResetPassword, isFalse);
    expect(client.auth.currentSession, isNull);
  });
  test('unknown email has the same request result and no session', () async {
    await service.sendCode('unknown@example.invalid');
    expect(calls.single['action'], 'request');
    expect(service.canResetPassword, isFalse);
    expect(client.auth.currentSession, isNull);
  });
  test('cannot change password without verified proof', () async {
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    expect(calls, isEmpty);
  });
  test('verification requires a receipt for the same email', () async {
    await expectLater(service.verifyCode('diver@example.invalid', '123456'),
        throwsStateError);
    await service.sendCode('diver@example.invalid');
    await expectLater(service.verifyCode('different@example.invalid', '123456'),
        throwsStateError);
    expect(calls, hasLength(1));
  });
  test(
      'verification normalizes code and completion sends only proof and password',
      () async {
    final other = SupabaseClient('https://other.example.invalid', 'fixture',
        authOptions: const AuthClientOptions(autoRefreshToken: false));
    addTearDown(other.dispose);
    await verified();
    expect(calls.last, {
      'action': 'verify',
      'receipt': receipt,
      'email': 'diver@example.invalid',
      'code': '123456'
    });
    expect(service.canResetPassword, isTrue);
    expect(client.auth.currentSession, isNull);
    await service.setNewPassword('LongFixturePassword!');
    expect(calls.last, {
      'action': 'complete',
      'proof': 'fixture-opaque-proof',
      'password': 'LongFixturePassword!'
    });
    expect(service.canResetPassword, isFalse);
    expect(client.auth.currentSession, isNull);
    expect(other.auth.currentSession, isNull);
    final count = calls.length;
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    expect(calls, hasLength(count));
  });
  test('incorrect code cannot unlock password changes', () async {
    await service.sendCode('diver@example.invalid');
    badCode = true;
    await expectLater(service.verifyCode('diver@example.invalid', '123456'),
        throwsA(isA<AuthException>()));
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    expect(calls.where((c) => c['action'] == 'complete'), isEmpty);
  });
  test('expired or incomplete proofs cannot unlock changes', () async {
    await service.sendCode('diver@example.invalid');
    expired = true;
    await expectLater(service.verifyCode('diver@example.invalid', '123456'),
        throwsStateError);
    expired = false;
    incomplete = true;
    await expectLater(service.verifyCode('diver@example.invalid', '123456'),
        throwsStateError);
    expect(service.canResetPassword, isFalse);
  });
  test('resending or changing email invalidates and cancels previous proof',
      () async {
    await verified();
    await service.sendCode('different@example.invalid');
    expect(calls[calls.length - 2]['action'], 'cancel');
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
  });
  test('definitive weak password errors remain retryable', () async {
    await verified();
    await expectLater(service.setNewPassword('short'), throwsStateError);
    expect(calls.where((c) => c['action'] == 'complete'), isEmpty);
    rejectPassword = true;
    await expectLater(service.setNewPassword('LongFixturePassword!'),
        throwsA(isA<AuthException>()));
    expect(service.canResetPassword, isTrue);
    rejectPassword = false;
    await service.setNewPassword('LongFixturePassword!');
    expect(service.canResetPassword, isFalse);
  });
  test('confirmed password change succeeds even when audit delivery is pending',
      () async {
    await verified();
    auditPending = true;
    await service.setNewPassword('LongFixturePassword!');
    expect(service.canResetPassword, isFalse);
  });
  test('uncertain results permit status checks without resubmitting password',
      () async {
    await verified();
    uncertain = true;
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    expect(calls.last, {'action': 'status', 'proof': 'fixture-opaque-proof'});
    expect(calls.where((c) => c['action'] == 'complete'), hasLength(1));
    uncertain = false;
    await service.setNewPassword('LongFixturePassword!');
    expect(calls.last['action'], 'status');
    expect(service.canResetPassword, isFalse);
  });
  test('transport errors do not permit a blind password retry', () async {
    await verified();
    transportFailure = true;
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    transportFailure = false;
    await service.setNewPassword('LongFixturePassword!');
    expect(calls.last['action'], 'status');
    expect(calls.where((c) => c['action'] == 'complete'), hasLength(1));
  });
  test('simultaneous submissions are rejected and issue only one update',
      () async {
    await verified();
    pending = Completer<void>();
    final first = service.setNewPassword('LongFixturePassword!');
    await Future<void>.delayed(Duration.zero);
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
    pending!.complete();
    await first;
    expect(calls.where((c) => c['action'] == 'complete'), hasLength(1));
  });
  test('cancellation closes isolated recovery and rejects reuse', () async {
    await verified();
    await service.dispose();
    expect(calls.last['action'], 'cancel');
    expect(client.auth.currentSession, isNull);
    await expectLater(
        service.sendCode('diver@example.invalid'), throwsStateError);
    await expectLater(
        service.setNewPassword('LongFixturePassword!'), throwsStateError);
  });
  test('malformed issuance response is rejected', () async {
    malformedRequest = true;
    await expectLater(
        service.sendCode('diver@example.invalid'), throwsStateError);
    expect(service.canResetPassword, isFalse);
  });
}
