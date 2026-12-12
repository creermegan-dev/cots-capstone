import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/supabase_config.dart';
import 'supabase_auth_service.dart';

/// Memory-only recovery capabilities. Native Auth tokens stay in a server-sealed
/// proof; neither this isolated client nor the shared app client signs in.
class PasswordRecoveryService {
  PasswordRecoveryService({SupabaseClient? client})
      : _client = client ??
            SupabaseClient(SupabaseConfig.url, SupabaseConfig.publishableKey,
                authOptions: const AuthClientOptions(autoRefreshToken: false));

  static const minimumPasswordLength = 12;
  final SupabaseClient _client;
  String? _email, _receipt, _proof;
  DateTime? _expiresAt;
  bool _closed = false, _updating = false, _uncertain = false;

  bool get canResetPassword =>
      !_closed &&
      _proof != null &&
      _expiresAt != null &&
      DateTime.now().isBefore(_expiresAt!);

  Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    try {
      final response = await _client.functions
          .invoke('password-recovery', body: body)
          .timeout(const Duration(seconds: 25));
      if (response.data is! Map) {
        throw StateError('Recovery is unavailable. Try again.');
      }
      return Map<String, dynamic>.from(response.data as Map);
    } on FunctionException catch (error) {
      final details = error.details;
      final code = details is Map ? details['code'] : null;
      if (body['action'] == 'complete' &&
          (error.status >= 500 || code == null)) {
        _uncertain = true;
        throw StateError('The request was interrupted. Tap Save again to check '
            'its status, or sign in with the new password.');
      }
      // Never expose raw function errors, credentials or request details.
      if (code == 'recovery_uncertain') {
        _uncertain = true;
        throw StateError(
            'The password change may have completed. Tap Save again '
            'to check its status, or sign in with the new password.');
      }
      const allowed = {
        'weak_password',
        'same_password',
        'reauthentication_needed',
        'session_not_found',
        'session_expired',
        'over_request_rate_limit'
      };
      throw AuthException('Recovery could not be completed.',
          code: allowed.contains(code) ? code as String : 'otp_expired');
    }
  }

  Future<void> sendCode(String email) async {
    _ensureOpen();
    if (_updating) throw StateError('Please wait for the password change.');
    await _cancelProof();
    _email = email.trim().toLowerCase();
    _receipt = null;
    _uncertain = false;
    final result = await _call({'action': 'request', 'email': _email});
    _ensureOpen();
    final receipt = result['receipt'];
    if (receipt is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(receipt)) {
      throw StateError('Recovery is unavailable. Try again.');
    }
    _receipt = receipt;
  }

  Future<void> verifyCode(String email, String code) async {
    _ensureOpen();
    if (_updating) throw StateError('Please wait for the password change.');
    _proof = null;
    _expiresAt = null;
    if (_receipt == null ||
        email.trim().toLowerCase() != _email ||
        !SupabaseAuthService.isValidCode(code)) {
      throw StateError('Request a recovery code for this email first.');
    }
    final result = await _call({
      'action': 'verify',
      'receipt': _receipt,
      'email': _email,
      'code': SupabaseAuthService.normalizeCode(code)
    });
    _ensureOpen();
    final proof = result['proof'];
    final expires = DateTime.tryParse('${result['expires_at'] ?? ''}');
    if (proof is! String ||
        proof.isEmpty ||
        expires == null ||
        !expires.isAfter(DateTime.now())) {
      throw StateError('Recovery has expired. Request a new code.');
    }
    _proof = proof;
    _expiresAt = expires;
    _receipt = null;
  }

  Future<void> setNewPassword(String password) async {
    if (!canResetPassword) {
      throw StateError('Recovery has expired. Request a new code.');
    }
    if (_updating) throw StateError('Please wait for the password change.');
    if (password.length < minimumPasswordLength) {
      throw StateError('Use at least $minimumPasswordLength characters.');
    }
    _updating = true;
    try {
      // A transport interruption permits only a status check, never a blind PUT.
      final result = await _call(_uncertain
          ? {'action': 'status', 'proof': _proof}
          : {'action': 'complete', 'proof': _proof, 'password': password});
      if (result['password_changed'] != true) {
        _uncertain = true;
        throw StateError('The result is still unconfirmed. Try signing in with '
            'the new password, or request a new recovery code later.');
      }
      // A server audit outbox delay must not misreport a confirmed password change.
      _proof = null;
      _expiresAt = null;
      _email = null;
      _uncertain = false;
    } on TimeoutException {
      _uncertain = true;
      throw StateError('The request was interrupted. Tap Save again to check '
          'its status, or sign in with the new password.');
    } on AuthException {
      rethrow;
    } on StateError {
      rethrow;
    } catch (_) {
      _uncertain = true;
      throw StateError(
          'The request was interrupted. Tap Save again to check its status.');
    } finally {
      _updating = false;
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Recovery is closed. Please start again.');
  }

  Future<void> _cancelProof() async {
    final proof = _proof;
    _proof = null;
    _expiresAt = null;
    if (proof != null) {
      try {
        await _call({'action': 'cancel', 'proof': proof});
      } on Object {
        // Server-side expiration remains authoritative.
      }
    }
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await _cancelProof();
    _receipt = null;
    _email = null;
    await _client.dispose();
  }
}
