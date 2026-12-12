import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../services/admin_account_service.dart';
import '../theme/admin_theme.dart';

/// Creates the account through [create]; replaced in tests.
typedef CreateAccount = Future<AdminAccountResult> Function(
    NewAccountRequest request);

/// Resends credentials through [resend]; replaced in tests.
typedef ResendCredentials = Future<AdminAccountResult> Function(String userId);

/// Opens the Add user dialog. Returns the result when an account was created.
Future<AdminAccountResult?> showAdminAddUserDialog(
  BuildContext context, {
  CreateAccount? create,
  ResendCredentials? resend,
}) {
  final service = AdminAccountService();
  return showDialog<AdminAccountResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AdminAddUserDialog(
      create: create ?? service.createAccount,
      resend: resend ?? service.resendCredentials,
    ),
  );
}

/// Administrator form for a new Diver account. The server generates a secure
/// temporary password, emails it, and forces a change on first sign-in.
class AdminAddUserDialog extends StatefulWidget {
  const AdminAddUserDialog({
    super.key,
    required this.create,
    required this.resend,
  });

  final CreateAccount create;
  final ResendCredentials resend;

  @override
  State<AdminAddUserDialog> createState() => _AdminAddUserDialogState();
}

class _AdminAddUserDialogState extends State<AdminAddUserDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _jobTitle = TextEditingController();
  final _organization = TextEditingController();

  bool _busy = false;
  String? _error;
  AdminAccountResult? _result;

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _jobTitle, _organization]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.create(NewAccountRequest(
        fullName: _name.text,
        email: _email.text,
        phone: _phone.text,
        jobTitle: _jobTitle.text,
        organization: _organization.text,
      ));
      if (!mounted) return;
      setState(() => _result = result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    final result = _result;
    if (result == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = await widget.resend(result.userId);
      if (!mounted) return;
      setState(() => _result = next);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return AlertDialog(
      title: Text(result == null ? 'Add user' : 'Account created'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: result == null ? _formBody() : _resultBody(result),
        ),
      ),
      actions: result == null
          ? [
              TextButton(
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const Key('create-account'),
                onPressed: _busy ? null : _submit,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: const Text('Create and email'),
              ),
            ]
          : [
              if (!result.emailSent)
                TextButton.icon(
                  key: const Key('resend-credentials'),
                  onPressed: _busy ? null : _resend,
                  icon: const Icon(Icons.forward_to_inbox_outlined, size: 18),
                  label: const Text('Resend email'),
                ),
              FilledButton(
                onPressed:
                    _busy ? null : () => Navigator.of(context).pop(result),
                child: const Text('Done'),
              ),
            ],
    );
  }

  Widget _formBody() {
    InputDecoration deco(String label, {String? hint, IconData? icon}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: icon == null ? null : Icon(icon, size: 20),
          isDense: true,
          border: const OutlineInputBorder(),
        );
    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Creates a Diver account. A secure temporary password is emailed '
            'to the person, and they must choose their own password on first '
            'sign-in. Field verification is still done by the Expert.',
            style: TextStyle(color: AdminColors.muted, height: 1.4),
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const Key('new-user-name'),
            controller: _name,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            decoration: deco('Full name', icon: Icons.person_outline),
            validator: (v) => (v ?? '').trim().length < 2
                ? "Enter the person's full name"
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const Key('new-user-email'),
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: deco('Email address',
                hint: 'name@example.com', icon: Icons.email_outlined),
            validator: (v) =>
                RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim())
                    ? null
                    : 'Enter a valid email address',
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _phone,
            enabled: !_busy,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            decoration:
                deco('Contact number (optional)', icon: Icons.phone_outlined),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _jobTitle,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            decoration: deco('Position (optional)',
                hint: 'e.g. Volunteer Diver', icon: Icons.badge_outlined),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _organization,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _busy ? null : _submit(),
            decoration: deco('Organization (optional)',
                icon: Icons.apartment_outlined),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!,
                key: const Key('add-user-error'),
                style: const TextStyle(color: AdminColors.statRed)),
          ],
        ],
      ),
    );
  }

  Widget _resultBody(AdminAccountResult result) {
    final expires = result.expiresAt;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              result.emailSent
                  ? Icons.mark_email_read_outlined
                  : Icons.report_gmailerrorred_outlined,
              color: result.emailSent
                  ? AdminColors.statGreen
                  : AdminColors.statYellow,
              size: 30,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                result.emailSent
                    ? 'Temporary password emailed to ${result.email}.'
                    : 'The account is ready, but the email was not sent.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          result.emailSent
              ? 'They must sign in with it and set their own password before '
                  'using the app.'
                  '${expires == null ? '' : ' It expires on ${DateFormat('MMM d, yyyy h:mm a').format(expires)}.'}'
              : (result.message ??
                  'Check the email settings, then use Resend email.'),
          style: const TextStyle(color: AdminColors.muted, height: 1.4),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: const TextStyle(color: AdminColors.statRed)),
        ],
      ],
    );
  }
}
