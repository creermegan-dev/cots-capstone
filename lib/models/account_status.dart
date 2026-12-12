/// Result of public.account_status(): whether the signed-in account still has
/// an Administrator-issued temporary password that must be replaced.
class AccountStatus {
  const AccountStatus({
    required this.mustChangePassword,
    this.temporaryPasswordExpiresAt,
    this.temporaryPasswordExpired = false,
    this.issuanceId,
    this.completionState = 'replacement_required',
    this.available = true,
  });

  static const none =
      AccountStatus(mustChangePassword: false, completionState: 'completed');
  static const unavailable = AccountStatus(
      mustChangePassword: true, completionState: 'unknown', available: false);

  /// Used when the server refuses a request with `password_change_required`
  /// before the status itself could be read.
  static const changeRequired = AccountStatus(mustChangePassword: true);

  final bool mustChangePassword;
  final DateTime? temporaryPasswordExpiresAt;
  final bool temporaryPasswordExpired;
  final String? issuanceId;
  final String completionState;
  final bool available;
  bool get canReplace =>
      available &&
      issuanceId != null &&
      completionState == 'replacement_required' &&
      !temporaryPasswordExpired;
  bool get canComplete =>
      available && issuanceId != null && completionState == 'ready_to_complete';
  bool get completed =>
      available && !mustChangePassword && completionState == 'completed';

  factory AccountStatus.fromJson(Object? json) {
    if (json is! Map ||
        json['protocol_version'] != 2 ||
        json['must_change_password'] is! bool ||
        json['temporary_password_expired'] is! bool) {
      return unavailable;
    }
    final expires = json['temporary_password_expires_at'];
    final state = json['completion_state'];
    final issuance = json['issuance_id'];
    final pending = json['must_change_password'] as bool;
    final expired = json['temporary_password_expired'] as bool;
    final validIssuance = issuance is String &&
        RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
            .hasMatch(issuance);
    if (!json.containsKey('issuance_id') ||
        !json.containsKey('temporary_password_expires_at') ||
        (issuance != null && !validIssuance) ||
        (expires != null &&
            (expires is! String || DateTime.tryParse(expires) == null)) ||
        (!pending && expired) ||
        (state == 'expired' && !expired) ||
        (state == 'ready_to_complete' && expired)) {
      return unavailable;
    }
    if (!const {
          'completed',
          'replacement_required',
          'ready_to_complete',
          'expired',
          'reissuing',
          'unknown'
        }.contains(state) ||
        (pending == (state == 'completed')) ||
        (pending &&
            (!validIssuance ||
                expires is! String ||
                DateTime.tryParse(expires) == null))) {
      return unavailable;
    }
    return AccountStatus(
      mustChangePassword: pending,
      available: state != 'unknown',
      issuanceId: issuance is String ? issuance : null,
      completionState: state as String,
      temporaryPasswordExpiresAt:
          expires is String ? DateTime.tryParse(expires)?.toLocal() : null,
      temporaryPasswordExpired: json['temporary_password_expired'] == true,
    );
  }
}
