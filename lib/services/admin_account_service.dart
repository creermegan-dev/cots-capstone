import 'package:supabase_flutter/supabase_flutter.dart';

/// Details entered by the Administrator for a new account.
class NewAccountRequest {
  const NewAccountRequest({
    required this.fullName,
    required this.email,
    this.phone = '',
    this.jobTitle = '',
    this.organization = '',
  });

  final String fullName;
  final String email;
  final String phone;
  final String jobTitle;
  final String organization;

  Map<String, dynamic> toBody() => <String, dynamic>{
        'action': 'create',
        'full_name': fullName.trim(),
        'email': email.trim(),
        'phone': phone.trim(),
        'job_title': jobTitle.trim(),
        'organization': organization.trim(),
      };
}

/// Outcome of creating an account or resending its temporary password.
class AdminAccountResult {
  const AdminAccountResult({
    required this.userId,
    required this.email,
    required this.emailSent,
    this.expiresAt,
    this.message,
  });

  final String userId;
  final String email;
  final bool emailSent;
  final DateTime? expiresAt;

  /// Server explanation when the account exists but the email failed.
  final String? message;
}

/// A refused request, with the server's explanation for the Administrator.
class AdminAccountException implements Exception {
  const AdminAccountException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Calls the admin-create-user Edge Function. The function checks that the
/// caller is the trusted Administrator, creates the account with a generated
/// temporary password, and emails it (Brevo).
class AdminAccountService {
  AdminAccountService({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _supabase => _client ?? Supabase.instance.client;

  Future<AdminAccountResult> createAccount(NewAccountRequest request) =>
      _invoke(request.toBody());

  Future<AdminAccountResult> resendCredentials(String userId) =>
      _invoke(<String, dynamic>{'action': 'resend', 'user_id': userId});

  Future<AdminAccountResult> _invoke(Map<String, dynamic> body) async {
    try {
      final response = await _supabase.functions
          .invoke('admin-create-user', body: body)
          .timeout(const Duration(seconds: 40));
      return parseResult(response.data, fallbackEmail: '${body['email'] ?? ''}');
    } on FunctionException catch (error) {
      final details = error.details;
      final map = details is Map ? details : const <String, dynamic>{};
      // 502: the account exists but the email failed; let the caller offer Resend.
      if (error.status == 502 && map['user_id'] is String) {
        return AdminAccountResult(
          userId: map['user_id'] as String,
          email: '${body['email'] ?? ''}',
          emailSent: false,
          message: map['error']?.toString(),
        );
      }
      throw AdminAccountException(
        map['error']?.toString() ??
            'The request failed (${error.status}). Try again.',
        statusCode: error.status,
      );
    }
  }

  /// Parses a successful Edge Function response.
  static AdminAccountResult parseResult(Object? data,
      {String fallbackEmail = ''}) {
    final map = data is Map ? data : const <String, dynamic>{};
    return AdminAccountResult(
      userId: '${map['user_id'] ?? ''}',
      email: '${map['email'] ?? fallbackEmail}',
      emailSent: map['email_sent'] == true,
      expiresAt: DateTime.tryParse('${map['expires_at'] ?? ''}')?.toLocal(),
      message: map['error']?.toString(),
    );
  }
}
