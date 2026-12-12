import 'package:cots_monitor/services/auth_service.dart';
import 'package:cots_monitor/services/supabase_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

User _user({List<UserIdentity>? identities}) => User(
      id: '00000000-0000-4000-8000-000000000009',
      appMetadata: const <String, dynamic>{},
      userMetadata: const <String, dynamic>{},
      aud: 'authenticated',
      createdAt: DateTime.utc(2026, 11, 26).toIso8601String(),
      email: 'old@example.invalid',
      identities: identities,
    );

UserIdentity _identity() => UserIdentity(
      id: 'old@example.invalid',
      userId: '00000000-0000-4000-8000-000000000009',
      identityData: const <String, dynamic>{},
      identityId: 'identity-1',
      provider: 'email',
      createdAt: DateTime.utc(2026, 11, 26).toIso8601String(),
      lastSignInAt: null,
    );

void main() {
  test('an already-registered email is detected from the sign-up reply', () {
    expect(
        SupabaseAuthService.isExistingAccountResponse(
            AuthResponse(user: _user(identities: const []))),
        isTrue);
  });

  test('a genuinely new account is not flagged', () {
    expect(
        SupabaseAuthService.isExistingAccountResponse(
            AuthResponse(user: _user(identities: [_identity()]))),
        isFalse);
    expect(
        SupabaseAuthService.isExistingAccountResponse(
            AuthResponse(user: _user())),
        isFalse,
        reason: 'missing identities is not proof the email exists');
  });

  test('the warning tells the person what to do', () {
    final message = AuthService.messageFor(const AuthException(
        'This email is already registered.',
        statusCode: '422',
        code: 'user_already_exists'));
    expect(message, contains('already registered'));
    expect(message, contains('Forgot password'));
  });
}
