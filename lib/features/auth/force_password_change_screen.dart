import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/cots_colors.dart';
import '../../providers/auth_provider.dart';
import 'auth_navigation.dart';
import 'widgets/cots_auth_password_field.dart';

/// Shown after an Administrator-created account signs in with its emailed
/// temporary password. Nothing else in the app opens until a new password is
/// saved; the server enforces the same lock (password_change_required).
class ForcePasswordChangeScreen extends StatefulWidget {
  const ForcePasswordChangeScreen({super.key});

  /// Matches the Supabase Auth minimum (minimum_password_length = 12 in
  /// supabase/config.toml).
  static const int minimumPasswordLength = 12;

  /// Shared password rule: at least [minimumPasswordLength] characters with a
  /// letter and a number, different from the temporary password.
  static String? validateNewPassword(String? value, String temporaryPassword) {
    final v = value ?? '';
    if (v.length < minimumPasswordLength) {
      return 'Use at least $minimumPasswordLength characters';
    }
    if (!RegExp(r'[A-Za-z]').hasMatch(v) || !RegExp(r'\d').hasMatch(v)) {
      return 'Include at least one letter and one number';
    }
    if (v == temporaryPassword) {
      return 'Choose a password different from the temporary one';
    }
    return null;
  }

  @override
  State<ForcePasswordChangeScreen> createState() =>
      _ForcePasswordChangeScreenState();
}

class _ForcePasswordChangeScreenState extends State<ForcePasswordChangeScreen> {
  final _form = GlobalKey<FormState>();
  final _temporary = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  @override
  void dispose() {
    _temporary.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = context.read<AuthProvider>();
    if (auth.isBusy) return;
    final completionOnly = auth.passwordCompletionOnly ||
        auth.requiredPasswordChange?.canReplace != true;
    if (!completionOnly && !(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    try {
      if (completionOnly) {
        await auth.retryTemporaryPasswordCompletion();
      } else {
        await auth.replaceTemporaryPassword(
            temporaryPassword: _temporary.text, newPassword: _password.text);
      }
      if (!mounted || auth.userModel == null || !auth.isAuthenticated) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Password saved. Welcome to COTS Monitor!'),
        ),
      );
    } catch (_) {
      // AuthProvider.lastError is shown below.
      if (mounted) setState(() {});
    } finally {
      if (mounted &&
          (auth.passwordCompletionOnly ||
              !auth.isAuthenticated ||
              auth.requiredPasswordChange == null)) {
        _temporary.clear();
        _password.clear();
        _confirm.clear();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final status = auth.requiredPasswordChange;
    final expired = status?.temporaryPasswordExpired ?? false;
    final expires = status?.temporaryPasswordExpiresAt;
    final busy = auth.isBusy;
    final completionOnly = auth.passwordCompletionOnly;
    final canReplace = status?.canReplace == true && !completionOnly;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFFF5FBFC),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        expired ? Icons.timer_off_outlined : Icons.lock_reset,
                        size: 48,
                        color: expired ? kDangerRed : kPrimaryTeal,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        expired
                            ? 'Temporary password expired'
                            : completionOnly
                                ? 'Finish account setup'
                                : canReplace
                                    ? 'Set your own password'
                                    : 'Account setup pending',
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(color: kDarkTeal),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        expired
                            ? 'This temporary password can no longer be used. '
                                'Ask the Administrator to send you new '
                                'credentials, then sign in again.'
                            : completionOnly
                                ? 'Your password update may already be saved. Retry completion without entering it again.'
                                : !canReplace
                                    ? 'Account status could not be confirmed, or credentials are being reissued. Reconnect and retry. Your account remains restricted.'
                                    : 'Your account was created by the Administrator. '
                                        'For your security, replace the temporary '
                                        'password from your email before using the app.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: kMutedGray, height: 1.4),
                      ),
                      if (!expired && expires != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Temporary password expires '
                          '${DateFormat('MMM d, yyyy h:mm a').format(expires)}.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: kMutedGray, fontSize: 12.5),
                        ),
                      ],
                      const SizedBox(height: 24),
                      if (canReplace) ...[
                        CotsAuthPasswordField(
                          key: const Key('temporary-password'),
                          controller: _temporary,
                          label: 'Temporary password',
                          hint: 'From your email',
                          autofillHints: const [AutofillHints.password],
                          textInputAction: TextInputAction.next,
                          validator: (v) => (v ?? '').isEmpty
                              ? 'Enter the temporary password from your email'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        CotsAuthPasswordField(
                          key: const Key('new-password'),
                          controller: _password,
                          label: 'New password',
                          hint:
                              'At least 12 characters, with a letter and a number',
                          textInputAction: TextInputAction.next,
                          validator: (v) =>
                              ForcePasswordChangeScreen.validateNewPassword(
                                  v, _temporary.text),
                        ),
                        const SizedBox(height: 14),
                        CotsAuthPasswordField(
                          key: const Key('confirm-password'),
                          controller: _confirm,
                          label: 'Confirm new password',
                          hint: 'Type the new password again',
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => busy ? null : _submit(),
                          validator: (v) => v == _password.text
                              ? null
                              : 'Passwords do not match',
                        ),
                      ],
                      if (auth.lastError != null) ...[
                        const SizedBox(height: 14),
                        Text(auth.lastError!,
                            key: const Key('password-change-error'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: kDangerRed)),
                      ],
                      if (!expired) ...[
                        const SizedBox(height: 20),
                        FilledButton(
                          key: Key(canReplace
                              ? 'save-new-password'
                              : 'retry-account-completion'),
                          onPressed: busy ? null : _submit,
                          style: FilledButton.styleFrom(
                              backgroundColor: kPrimaryTeal,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 14)),
                          child: busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : Text(canReplace
                                  ? 'Save new password'
                                  : completionOnly
                                      ? 'Retry account completion'
                                      : 'Retry account status'),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed:
                            busy ? null : () => confirmAndSignOut(context),
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
