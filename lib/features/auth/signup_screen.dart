import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/cots_colors.dart';
import '../../core/root_scaffold_messenger.dart';
import '../../models/user_model.dart';
import '../../providers/auth_provider.dart';
import '../../services/auth_service.dart';
import 'auth_navigation.dart';
import 'login_screen.dart';
import 'widgets/auth_layout.dart';
import 'widgets/auth_responsive_scaffold.dart';
import 'widgets/cots_auth_dropdown.dart';
import 'widgets/cots_auth_password_field.dart';
import 'widgets/cots_auth_text_field.dart';
import 'widgets/cots_gradient_primary_button.dart';

/// Create Account screen — responsive marine-themed signup with validation.
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  String _role = '';
  String? _organization;

  static const _roles = UserModel.positionOptions;

  static const _organizations = <String>[
    'Great Barrier Reef Marine Park',
    'Local Reef Conservation NGO',
    'University Research Unit',
    'Government Fisheries',
    'Private contractor',
  ];

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  String? _validateName(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Enter your full name';
    if (s.length < 2) return 'Enter a valid name';
    return null;
  }

  String? _validateEmail(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Enter your email';
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s);
    if (!ok) return 'Enter a valid email address';
    return null;
  }

  String? _validatePhone(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return null; // optional
    final digits = s.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 8) return 'Enter a valid contact number';
    return null;
  }

  String? _validateRole(String? v) {
    if (v == null || v.isEmpty) return 'Select your role';
    return null;
  }

  static List<DropdownMenuItem<String>> _roleItems() => [
        const DropdownMenuItem<String>(
          value: '',
          child: Text('Select your role', overflow: TextOverflow.ellipsis),
        ),
        ..._roles.map(
          (r) => DropdownMenuItem<String>(
            value: r,
            child: Text(r, overflow: TextOverflow.ellipsis),
          ),
        ),
      ];

  String? _validatePassword(String? v) {
    final s = v ?? '';
    if (s.isEmpty) return 'Create a password';
    // Matches Supabase Auth minimum_password_length (supabase/config.toml).
    if (s.length < 12) return 'Use at least 12 characters';
    return null;
  }

  String? _validateConfirm(String? v) {
    final s = v ?? '';
    if (s.isEmpty) return 'Confirm your password';
    if (s != _passwordCtrl.text) return 'Passwords do not match';
    return null;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    auth.clearLastError();

    try {
      await auth.signUp(
        fullName: _nameCtrl.text,
        email: _emailCtrl.text,
        phoneNumber: _phoneCtrl.text,
        positionRole: _role,
        organization: _organization,
        password: _passwordCtrl.text,
      );
      final needsConfirmation = auth.signupRequiresEmailConfirmation;
      if (auth.isAuthenticated) await auth.signOut();
      if (!mounted) return;
      if (needsConfirmation) {
        await _showEmailConfirmationDialog(auth);
        if (!mounted) return;
      }
      resetToAuthRoot(context);
      kRootScaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: kDarkTeal,
          content: Text(
            needsConfirmation
                ? 'Account created. Sign in and enter the code from your email.'
                : 'Account created. Sign in with your email and password.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = auth.lastError ?? AuthService.messageFor(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: kDangerRed,
          duration: const Duration(seconds: 6),
          content: Text(msg),
        ),
      );
    }
  }

  Future<void> _showEmailConfirmationDialog(AuthProvider auth) async {
    var resending = false;
    String? status;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Account created'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your account was created. We emailed a 6-digit code to '
                '${_emailCtrl.text.trim()}. Sign in with your email and '
                'password, then enter that code. You only need it once.',
              ),
              if (status != null) ...[
                const SizedBox(height: 12),
                Text(status!),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: resending
                  ? null
                  : () async {
                      setDialogState(() {
                        resending = true;
                        status = null;
                      });
                      try {
                        await auth.resendSignupConfirmation(
                          _emailCtrl.text,
                        );
                        status = 'A new code was sent. Use the newest email.';
                      } catch (_) {
                        status = auth.lastError ??
                            'The email could not be resent. Try again later.';
                      }
                      if (dialogContext.mounted) {
                        setDialogState(() => resending = false);
                      }
                    },
              child: Text(resending ? 'Sending...' : 'Resend code'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Go to login'),
            ),
          ],
        ),
      ),
    );
  }

  void _goLogin() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      );
    }
  }

  void _goLanding() {
    resetToAuthRoot(context);
  }

  double get _fieldGap => authUseDesktopFields(context) ? 14 : 18;

  Widget _buildFields(AuthProvider auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CotsAuthTextField(
          controller: _nameCtrl,
          label: 'Full Name',
          hint: 'Enter your full name',
          prefixIcon: Icons.person_outline_rounded,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.name],
          validator: _validateName,
        ),
        SizedBox(height: _fieldGap),
        CotsAuthTextField(
          controller: _emailCtrl,
          label: 'Email Address',
          hint: 'Enter your email',
          prefixIcon: Icons.mail_outline_rounded,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.email],
          validator: _validateEmail,
        ),
        SizedBox(height: _fieldGap),
        CotsAuthPasswordField(
          controller: _passwordCtrl,
          label: 'Password',
          hint: 'Create a password',
          textInputAction: TextInputAction.next,
          validator: _validatePassword,
        ),
        SizedBox(height: _fieldGap),
        CotsAuthPasswordField(
          controller: _confirmCtrl,
          label: 'Confirm Password',
          hint: 'Confirm your password',
          textInputAction: TextInputAction.next,
          validator: _validateConfirm,
        ),
        SizedBox(height: _fieldGap),
        CotsAuthTextField(
          controller: _phoneCtrl,
          label: 'Contact Number (optional)',
          hint: 'Enter your contact number',
          prefixIcon: Icons.phone_outlined,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[\d+\-\s().]')),
          ],
          validator: _validatePhone,
        ),
        SizedBox(height: _fieldGap),
        CotsAuthDropdown<String>(
          label: 'Position / Role',
          hint: 'Select your role',
          prefixIcon: Icons.work_outline_rounded,
          value: _role,
          items: _roleItems(),
          onChanged: (v) => setState(() => _role = v ?? ''),
          validator: _validateRole,
        ),
        SizedBox(height: _fieldGap),
        CotsAuthDropdown<String?>(
          label: 'Organization (Optional)',
          hint: 'Select organization (optional)',
          prefixIcon: Icons.business_outlined,
          value: _organization,
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('No organization', overflow: TextOverflow.ellipsis),
            ),
            ..._organizations.map(
              (o) => DropdownMenuItem<String?>(
                value: o,
                child: Text(o, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
          onChanged: (v) => setState(() => _organization = v),
        ),
        SizedBox(height: authUseDesktopFields(context) ? 22 : 26),
        CotsGradientPrimaryButton(
          label: 'Register',
          isLoading: auth.isBusy,
          onPressed: _submit,
        ),
      ],
    );
  }

  Widget _buildFooter(AuthProvider auth) {
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Already have an account? ',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: authUseDesktopFields(context)
                    ? AuthTokens.subtitleGray
                    : kMutedGray,
              ),
        ),
        GestureDetector(
          onTap: auth.isBusy ? null : _goLogin,
          child: Text(
            'Log In',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AuthTokens.focusTeal,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final isMobile = authLayoutModeOf(context) == AuthLayoutMode.mobile;

    final form = Form(
      key: _formKey,
      child: isMobile
          ? AuthMobileFormCard(child: _buildFields(auth))
          : _buildFields(auth),
    );

    return AuthResponsiveScaffold(
      mobileAppBarTitle: 'Create Account',
      showMobileBackButton: false,
      onBackToLanding: auth.isBusy ? null : _goLanding,
      mobileHeader: const AuthMobileHeader(),
      desktopHeader: const AuthCardHeader(
        showLogo: false,
        title: 'Create Account',
        subtitle: 'Join COTS Monitor to help protect coral reefs.',
      ),
      formChild: form,
      footer: _buildFooter(auth),
    );
  }
}
