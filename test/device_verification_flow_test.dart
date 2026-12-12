import 'dart:async';
import 'dart:math';
import 'dart:io';

import 'package:cots_monitor/core/device_identity.dart';
import 'package:cots_monitor/models/account_status.dart';
import 'package:cots_monitor/models/pending_email_verification.dart';
import 'package:cots_monitor/models/user_model.dart';
import 'package:cots_monitor/providers/auth_provider.dart';
import 'package:cots_monitor/services/supabase_auth_service.dart';
import 'package:cots_monitor/services/offline_profile_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cots_monitor/features/auth/force_password_change_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FixedDeviceSecret implements DeviceSecretSource {
  @override
  Future<String> readOrCreate() async => 'A' * 43;
}

/// In-memory stand-in for Supabase Auth and the register_device RPC.
class _FakeAuthService extends SupabaseAuthService {
  _FakeAuthService({this.emailConfirmed = true})
      : super(
          client: SupabaseClient(
            'http://localhost:54321',
            'test-publishable-key',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
        );

  bool emailConfirmed;
  Object? registerError;
  final List<String> calls = <String>[];
  final List<String> trustResults = <String>[];
  final StreamController<AuthState> _events =
      StreamController<AuthState>.broadcast();
  Session? _session;

  Session _newSession() => Session(
        accessToken: 'header.payload.signature',
        tokenType: 'bearer',
        user: User(
          id: '00000000-0000-4000-8000-000000000001',
          appMetadata: const <String, dynamic>{},
          userMetadata: const <String, dynamic>{},
          aud: 'authenticated',
          createdAt: DateTime.utc(2026).toIso8601String(),
          email: 'diver@example.invalid',
        ),
      );

  void _signedIn() {
    _session = _newSession();
    _events.add(AuthState(AuthChangeEvent.signedIn, _session));
  }

  @override
  Stream<AuthState> authStateChanges() => _events.stream;

  @override
  Session? get currentSession => _session;

  @override
  Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    calls.add('signIn');
    if (!emailConfirmed) {
      throw const AuthException(
        'Email not confirmed',
        statusCode: '400',
        code: 'email_not_confirmed',
      );
    }
    _signedIn();
    return AuthResponse(session: _session);
  }

  @override
  Future<String> registerDevice(String deviceSecret) async {
    calls.add('registerDevice');
    if (registerError != null) throw registerError!;
    expect(DeviceIdentity.isValidSecret(deviceSecret), isTrue);
    return trustResults.isEmpty
        ? SupabaseAuthService.deviceTrusted
        : trustResults.removeAt(0);
  }

  @override
  Future<void> sendLoginCode(String email) async => calls.add('sendLoginCode');

  @override
  Future<void> resendSignupConfirmation(String email) async =>
      calls.add('resendSignup');

  @override
  Future<AuthResponse> verifyLoginCode({
    required String email,
    required String code,
  }) async {
    calls.add('verifyLoginCode:$code');
    _signedIn();
    return AuthResponse(session: _session);
  }

  @override
  Future<AuthResponse> verifySignupCode({
    required String email,
    required String code,
  }) async {
    calls.add('verifySignupCode:$code');
    emailConfirmed = true;
    _signedIn();
    return AuthResponse(session: _session);
  }

  @override
  Future<void> completeSignupProfile() async => calls.add('completeProfile');

  @override
  Future<UserModel> loadProfile(User user) async {
    calls.add('loadProfile');
    if (profileError != null) throw profileError!;
    return UserModel(
      uid: user.id,
      fullName: 'Test Diver',
      email: user.email ?? '',
      phoneNumber: '',
      role: 'Volunteer Diver',
      organization: '',
      assignedArea: '',
      createdAt: null,
      profileImage: '',
      isActive: true,
    );
  }

  @override
  Future<void> logActivity(String activity,
      {String outcome = 'success'}) async {
    calls.add('log:$activity');
  }

  /// Administrator-created account state returned by account_status.
  AccountStatus status = AccountStatus.none;
  Object? statusError;
  Object? profileError;
  Object? changeError;
  int completionFailures = 0;
  bool loseCompletionResponse = false;
  Completer<void>? completionPause;
  static const issuance = '00000000-0000-4000-8000-000000000031';
  AccountStatus pendingStatus([String state = 'replacement_required']) =>
      AccountStatus(
          mustChangePassword: true,
          issuanceId: issuance,
          completionState: state,
          temporaryPasswordExpiresAt:
              DateTime.now().add(const Duration(days: 3)));
  String temporaryPassword = 'Temp-Pass-42';
  bool passwordChanged = false;

  @override
  Future<AccountStatus> accountStatus() async {
    calls.add('accountStatus');
    if (statusError != null) throw statusError!;
    return status;
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    calls.add('changePassword');
    if (currentPassword != temporaryPassword) {
      throw const AuthException('Invalid login credentials',
          statusCode: '400', code: 'invalid_credentials');
    }
    passwordChanged = true;
    temporaryPassword = newPassword;
    status = pendingStatus("ready_to_complete");
    _events.add(AuthState(AuthChangeEvent.userUpdated, _session));
    if (changeError != null) throw changeError!;
  }

  @override
  Future<void> completePasswordChange() async {
    calls.add('completePasswordChange');
    if (!passwordChanged) throw Exception('password_not_changed');
    status = AccountStatus.none;
  }

  @override
  Future<AccountStatus> completeTemporaryPasswordChange(
      String issuanceId) async {
    calls.add('completeTemporaryPasswordChange');
    expect(issuanceId, issuance);
    if (completionPause != null) await completionPause!.future;
    if (completionFailures-- > 0) {
      throw const SocketException('Local network unavailable');
    }
    if (!passwordChanged) throw Exception('password_not_changed');
    status = AccountStatus.none;
    if (loseCompletionResponse) {
      loseCompletionResponse = false;
      throw const SocketException('Response lost after commit');
    }
    return status;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    _session = null;
    _events.add(const AuthState(AuthChangeEvent.signedOut, null));
  }
}

AuthProvider _provider(_FakeAuthService service) => AuthProvider(
      supabaseAuthService: service,
      deviceSecretSource: _FixedDeviceSecret(),
      useSupabaseForTesting: true,
    );

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
      'unavailable authorization on restart fails closed despite a cached profile',
      () async {
    final service = _FakeAuthService().._signedIn();
    final online = _provider(service);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(online.userModel?.fullName, 'Test Diver');
    const store = OfflineProfileStore();
    expect(await store.restore('another-user', 'A' * 43), isNull);
    expect(await store.restore(online.userModel!.uid, 'B' * 43), isNull);
    online.dispose();

    service.registerError =
        AuthRetryableFetchException(message: 'Network unavailable');
    final offline = _provider(service);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(offline.userModel, isNull);
    expect(offline.requiredPasswordChange?.available, isFalse);
    expect(offline.usingOfflineProfile, isFalse);
    offline.dispose();

    service.registerError =
        const PostgrestException(message: 'denied', code: '42501');
    final denied = _provider(service);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(denied.userModel, isNull);
    expect(denied.usingOfflineProfile, isFalse);
    denied.dispose();

    service.registerError = const SocketException('offline');
    final cleared = _provider(service);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(cleared.userModel, isNull);
    expect(cleared.lastError, isNot(contains('SocketException')));
    cleared.dispose();
  });

  test('offline restart without a trusted profile remains blocked', () async {
    final service = _FakeAuthService()
      .._signedIn()
      ..registerError = const SocketException('offline');
    final auth = _provider(service);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(auth.userModel, isNull);
    expect(auth.usingOfflineProfile, isFalse);
    auth.dispose();
  });

  test('trusted device signs in with password only', () async {
    final service = _FakeAuthService();
    final auth = _provider(service);

    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await _settle();

    expect(auth.pendingEmailVerification, isNull);
    expect(auth.userModel?.fullName, 'Test Diver');
    expect(service.calls, isNot(contains('sendLoginCode')));
    expect(service.calls.indexOf('registerDevice'),
        lessThan(service.calls.indexOf('loadProfile')));
  });

  test('new device needs the emailed code before any data loads', () async {
    final service = _FakeAuthService()
      ..trustResults.addAll(<String>[
        SupabaseAuthService.deviceVerificationRequired,
        SupabaseAuthService.deviceTrusted,
      ]);
    final auth = _provider(service);

    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await _settle();

    expect(auth.pendingEmailVerification?.reason,
        EmailVerificationReason.newDevice);
    expect(auth.userModel, isNull);
    expect(service.calls, contains('sendLoginCode'));
    expect(service.calls, isNot(contains('loadProfile')));

    await auth.verifyEmailCode('123 456');
    await _settle();

    expect(service.calls, contains('verifyLoginCode:123 456'));
    expect(auth.pendingEmailVerification, isNull);
    expect(auth.userModel, isNotNull);
  });

  test('resend respects the 60-second cooldown', () async {
    final service = _FakeAuthService()
      ..trustResults.add(SupabaseAuthService.deviceVerificationRequired);
    final auth = _provider(service);

    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await auth.resendEmailCode();

    expect(service.calls.where((c) => c == 'sendLoginCode'), hasLength(1));
  });

  test('first sign-in verifies the signup code, then the password', () async {
    final service = _FakeAuthService(emailConfirmed: false)
      ..trustResults.addAll(<String>[
        SupabaseAuthService.deviceVerificationRequired,
        SupabaseAuthService.deviceTrusted,
      ]);
    final auth = _provider(service);

    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await _settle();

    expect(auth.pendingEmailVerification?.reason,
        EmailVerificationReason.firstLogin);
    expect(auth.isAuthenticated, isFalse);
    // The signup email already contains the code; nothing is re-sent.
    expect(service.calls, isNot(contains('resendSignup')));

    await auth.verifyEmailCode('654321');
    await _settle();

    expect(
        service.calls,
        containsAllInOrder(<String>[
          'verifySignupCode:654321',
          'registerDevice',
          'signIn',
          'registerDevice',
          'completeProfile',
          'loadProfile',
        ]));
    expect(auth.pendingEmailVerification, isNull);
    expect(auth.userModel, isNotNull);
  });

  test('malformed codes are rejected without contacting Supabase', () async {
    final service = _FakeAuthService()
      ..trustResults.add(SupabaseAuthService.deviceVerificationRequired);
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    service.calls.clear();

    await expectLater(auth.verifyEmailCode('12ab'), throwsFormatException);
    expect(service.calls, isEmpty);
    expect(auth.pendingEmailVerification, isNotNull);
  });

  test('a code that does not complete verification keeps data locked',
      () async {
    final service = _FakeAuthService()
      ..trustResults.addAll(<String>[
        SupabaseAuthService.deviceVerificationRequired,
        SupabaseAuthService.deviceVerificationRequired,
      ]);
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');

    await expectLater(auth.verifyEmailCode('123456'), throwsStateError);
    expect(auth.userModel, isNull);
    expect(auth.lastError, contains('could not be verified'));
  });

  test('cancel signs out and clears the pending step', () async {
    final service = _FakeAuthService()
      ..trustResults.add(SupabaseAuthService.deviceVerificationRequired);
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');

    await auth.cancelEmailVerification();
    await _settle();

    expect(service.calls, contains('signOut'));
    expect(auth.pendingEmailVerification, isNull);
    expect(auth.isAuthenticated, isFalse);
  });

  test('activity log: sign-in and sign-out are recorded', () async {
    final service = _FakeAuthService()
      ..trustResults.add(SupabaseAuthService.deviceTrusted);
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await _settle();
    expect(service.calls, contains('log:login'));

    await auth.signOut();
    await _settle();
    expect(service.calls.indexOf('log:logout'),
        lessThan(service.calls.indexOf('signOut')));
  });

  test('activity log: no sign-in is recorded before the device is verified',
      () async {
    final service = _FakeAuthService()
      ..trustResults.add(SupabaseAuthService.deviceVerificationRequired);
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await _settle();
    expect(service.calls, isNot(contains('log:login')));
  });

  test('admin-created account must replace its temporary password first',
      () async {
    final service = _FakeAuthService()
      ..status = AccountStatus(
        mustChangePassword: true,
        issuanceId: _FakeAuthService.issuance,
        temporaryPasswordExpiresAt: DateTime.now().add(const Duration(days: 3)),
      );
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'Temp-Pass-42');
    await _settle();

    expect(auth.requiredPasswordChange?.mustChangePassword, isTrue);
    expect(auth.userModel, isNull, reason: 'no app data before the change');
    expect(service.calls, isNot(contains('loadProfile')));

    await expectLater(
      auth.replaceTemporaryPassword(
          temporaryPassword: 'wrong', newPassword: 'NewPass123'),
      throwsA(isA<AuthException>()),
    );
    expect(auth.lastError, contains('temporary password is incorrect'));
    expect(auth.requiredPasswordChange, isNotNull);

    await auth.replaceTemporaryPassword(
        temporaryPassword: 'Temp-Pass-42', newPassword: 'NewPass123');
    await _settle();
    expect(auth.requiredPasswordChange, isNull);
    expect(auth.userModel?.fullName, 'Test Diver');
    expect(
        service.calls,
        containsAllInOrder(<String>[
          'changePassword',
          'completeTemporaryPasswordChange',
          'loadProfile'
        ]));
  });

  test('server lock without status still shows the password screen', () async {
    final service = _LockedProfileService();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await _settle();
    expect(auth.requiredPasswordChange, isNotNull);
    expect(auth.userModel, isNull);
  });

  test('temporary password error messages are friendly', () {
    expect(
        AuthProvider.temporaryPasswordErrorMessage(
            Exception('temporary_password_expired')),
        contains('expired'));
    expect(
        AuthProvider.temporaryPasswordErrorMessage(
            Exception('password_not_changed')),
        contains('different'));
  });

  group('helpers', () {
    test('device secrets are 43-character base64url values', () {
      final secret = DeviceIdentity.generateSecret(Random(7));
      expect(secret, hasLength(43));
      expect(DeviceIdentity.isValidSecret(secret), isTrue);
      expect(DeviceIdentity.isValidSecret('short'), isFalse);
    });

    test('codes are normalized and validated', () {
      expect(SupabaseAuthService.normalizeCode(' 123-456 '), '123456');
      expect(SupabaseAuthService.isValidCode('123 456'), isTrue);
      expect(SupabaseAuthService.isValidCode('12345'), isFalse);
      expect(SupabaseAuthService.isValidCode('12345a'), isFalse);
    });

    test('email-not-confirmed errors are recognized', () {
      expect(
        SupabaseAuthService.isEmailNotConfirmed(
          const AuthException('x', code: 'email_not_confirmed'),
        ),
        isTrue,
      );
      expect(
        SupabaseAuthService.isEmailNotConfirmed(
          const AuthException('Invalid login credentials',
              code: 'invalid_credentials'),
        ),
        isFalse,
      );
    });

    test('resend cooldown counts down from 60 seconds', () {
      final sent = DateTime(2026, 10, 30, 12);
      final pending = const PendingEmailVerification(
        email: 'd@example.invalid',
        reason: EmailVerificationReason.newDevice,
      ).withCodeSentAt(sent);
      expect(pending.secondsUntilResend(sent), 60);
      expect(
          pending.secondsUntilResend(sent.add(const Duration(seconds: 59))), 1);
      expect(
          pending.secondsUntilResend(sent.add(const Duration(seconds: 60))), 0);
      expect(
          pending.secondsUntilResend(sent.add(const Duration(seconds: 61))), 0);
    });
  });
  test('failed completion retries without the invalidated temporary password',
      () async {
    final service = _FakeAuthService()..completionFailures = 1;
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await expectLater(
        auth.replaceTemporaryPassword(
            temporaryPassword: 'Temp-Pass-42',
            newPassword: 'ReplacementPassword42'),
        throwsA(isA<SocketException>()));
    expect(auth.userModel, isNull);
    expect(auth.requiredPasswordChange, isNotNull);
    expect(auth.passwordCompletionOnly, isTrue);
    await auth.retryTemporaryPasswordCompletion();
    expect(auth.requiredPasswordChange, isNull);
    expect(auth.userModel, isNotNull);
    expect(service.calls.where((c) => c == 'changePassword'), hasLength(1));
    expect(service.calls.where((c) => c == 'completeTemporaryPasswordChange'),
        hasLength(2));
    auth.dispose();
  });

  test('restart restores completion-only state from the server witness',
      () async {
    final service = _FakeAuthService()..passwordChanged = true;
    service.status = service.pendingStatus('ready_to_complete');
    service._signedIn();
    final auth = _provider(service);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(auth.passwordCompletionOnly, isTrue);
    await auth.retryTemporaryPasswordCompletion();
    expect(auth.userModel, isNotNull);
    expect(service.calls, isNot(contains('changePassword')));
    auth.dispose();
  });

  test('lost completion response is reconciled without another password change',
      () async {
    final service = _FakeAuthService()..loseCompletionResponse = true;
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await expectLater(
        auth.replaceTemporaryPassword(
            temporaryPassword: 'Temp-Pass-42',
            newPassword: 'ReplacementPassword42'),
        throwsA(isA<SocketException>()));
    expect(auth.userModel, isNull);
    await auth.retryTemporaryPasswordCompletion();
    expect(auth.userModel, isNotNull);
    expect(service.calls.where((c) => c == 'changePassword'), hasLength(1));
    expect(service.calls.where((c) => c == 'completeTemporaryPasswordChange'),
        hasLength(1));
    auth.dispose();
  });

  test('uncertain Auth response reconciles a real server witness', () async {
    final service = _FakeAuthService()
      ..changeError = const SocketException('Uncertain response');
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await expectLater(
        auth.replaceTemporaryPassword(
            temporaryPassword: 'Temp-Pass-42',
            newPassword: 'ReplacementPassword42'),
        throwsA(isA<SocketException>()));
    expect(auth.passwordCompletionOnly, isTrue);
    await auth.retryTemporaryPasswordCompletion();
    expect(auth.userModel, isNotNull);
    expect(service.calls.where((c) => c == 'changePassword'), hasLength(1));
    auth.dispose();
  });

  test(
      'profile retry after committed completion does not repeat replacement or completion',
      () async {
    final service = _FakeAuthService()
      ..profileError = const SocketException('Profile unavailable');
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await auth.replaceTemporaryPassword(
        temporaryPassword: 'Temp-Pass-42',
        newPassword: 'ReplacementPassword42');
    expect(auth.requiredPasswordChange, isNull);
    expect(auth.userModel, isNull);
    service.profileError = null;
    await auth.refreshProfile();
    expect(auth.userModel, isNotNull);
    expect(service.calls.where((c) => c == 'changePassword'), hasLength(1));
    expect(service.calls.where((c) => c == 'completeTemporaryPasswordChange'),
        hasLength(1));
    auth.dispose();
  });

  test(
      'unavailable status cannot authorize replacement, completion, or profile loading',
      () async {
    final service = _FakeAuthService()
      ..statusError = const SocketException('Status unavailable');
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    expect(auth.requiredPasswordChange?.available, isFalse);
    await expectLater(
        auth.retryTemporaryPasswordCompletion(), throwsStateError);
    expect(service.calls, isNot(contains('changePassword')));
    expect(service.calls, isNot(contains('completeTemporaryPasswordChange')));
    expect(service.calls, isNot(contains('loadProfile')));
    auth.dispose();
  });

  test(
      'concurrent submission and sign-out cannot restore a completed account locally',
      () async {
    final service = _FakeAuthService()..completionPause = Completer<void>();
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    final first = auth.replaceTemporaryPassword(
        temporaryPassword: 'Temp-Pass-42',
        newPassword: 'ReplacementPassword42');
    while (!service.calls.contains('completeTemporaryPasswordChange')) {
      await _settle();
    }
    await expectLater(
        auth.retryTemporaryPasswordCompletion(), throwsStateError);
    await auth.signOut();
    service.completionPause!.complete();
    await first;
    expect(auth.isAuthenticated, isFalse);
    expect(auth.userModel, isNull);
    expect(service.calls, isNot(contains('loadProfile')));
    auth.dispose();
  });

  test(
      'account switching discards late completion results and releases busy state',
      () async {
    final service = _FakeAuthService()..completionPause = Completer<void>();
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    final first = auth.replaceTemporaryPassword(
        temporaryPassword: 'Temp-Pass-42',
        newPassword: 'ReplacementPassword42');
    while (!service.calls.contains('completeTemporaryPasswordChange')) {
      await _settle();
    }
    service.status = AccountStatus.none;
    service._session = Session(
        accessToken: 'header.payload.signature',
        tokenType: 'bearer',
        user: const User(
            id: '00000000-0000-4000-8000-000000000099',
            appMetadata: {},
            userMetadata: {},
            aud: 'authenticated',
            createdAt: '2026-12-10T00:00:00Z'));
    service._events.add(AuthState(AuthChangeEvent.signedIn, service._session));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    service.completionPause!.complete();
    await first;
    expect(auth.userModel?.uid, '00000000-0000-4000-8000-000000000099');
    expect(auth.isBusy, isFalse);
    expect(auth.passwordCompletionOnly, isFalse);
    auth.dispose();
  });

  test(
      'session expiry during completion keeps the gate and permits fresh sign-in',
      () async {
    final service = _FakeAuthService()..completionFailures = 1;
    service.status = service.pendingStatus();
    final auth = _provider(service);
    await auth.signIn(email: 'diver@example.invalid', password: 'pw');
    await expectLater(
        auth.replaceTemporaryPassword(
            temporaryPassword: 'Temp-Pass-42',
            newPassword: 'ReplacementPassword42'),
        throwsA(isA<SocketException>()));
    service.statusError =
        const AuthException('Session expired', code: 'session_not_found');
    await expectLater(
        auth.retryTemporaryPasswordCompletion(), throwsStateError);
    expect(auth.requiredPasswordChange, isNotNull);
    expect(auth.userModel, isNull);
    expect(auth.passwordCompletionOnly, isTrue);
    service.statusError = null;
    await auth.signOut();
    await auth.signIn(
        email: 'diver@example.invalid', password: 'ReplacementPassword42');
    expect(auth.passwordCompletionOnly, isTrue);
    await auth.retryTemporaryPasswordCompletion();
    expect(auth.userModel, isNotNull);
    expect(service.calls.where((c) => c == 'changePassword'), hasLength(1));
    auth.dispose();
  });

  test(
      'expired or reissuing credentials cannot submit a native password update',
      () async {
    for (final state in ['expired', 'reissuing']) {
      final service = _FakeAuthService();
      service.status = AccountStatus(
          mustChangePassword: true,
          issuanceId: _FakeAuthService.issuance,
          completionState: state,
          temporaryPasswordExpired: state == 'expired');
      final auth = _provider(service);
      await auth.signIn(email: 'diver@example.invalid', password: 'pw');
      await expectLater(
          auth.replaceTemporaryPassword(
              temporaryPassword: 'Temp-Pass-42',
              newPassword: 'ReplacementPassword42'),
          throwsStateError);
      expect(auth.userModel, isNull);
      expect(service.calls, isNot(contains('changePassword')));
      expect(service.calls, isNot(contains('completeTemporaryPasswordChange')));
      auth.dispose();
    }
  });

  for (final width in [360.0, 1400.0]) {
    testWidgets('completion-only screen hides credentials at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = _FakeAuthService()..passwordChanged = true;
      service.status = service.pendingStatus('ready_to_complete');
      final auth = _provider(service);
      await tester.runAsync(
          () => auth.signIn(email: 'diver@example.invalid', password: 'pw'));
      await tester.pumpWidget(ChangeNotifierProvider.value(
          value: auth,
          child: MaterialApp(
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!),
              home: const ForcePasswordChangeScreen())));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('temporary-password')), findsNothing);
      expect(find.byKey(const Key('new-password')), findsNothing);
      expect(find.byKey(const Key('retry-account-completion')), findsOneWidget);
      await tester
          .ensureVisible(find.byKey(const Key('retry-account-completion')));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('retry-account-completion')));
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pumpAndSettle();
      expect(service.calls, isNot(contains('changePassword')));
      expect(auth.userModel, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      auth.dispose();
    });
  }
}

/// Server refuses data with password_change_required (older app state).
class _LockedProfileService extends _FakeAuthService {
  @override
  Future<UserModel> loadProfile(User user) async {
    calls.add('loadProfile');
    throw Exception('PostgrestException(message: password_change_required)');
  }
}
