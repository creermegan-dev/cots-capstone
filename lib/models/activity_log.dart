/// One entry of the Activity Logs / audit trail (public.audit_events), as
/// returned by public.search_activity_logs (20261126000100_activity_logs.sql).
class ActivityLogEntry {
  const ActivityLogEntry({
    required this.id,
    required this.createdAt,
    required this.actorId,
    required this.actorName,
    required this.actorEmail,
    required this.actorRole,
    required this.action,
    required this.module,
    required this.description,
    required this.status,
    required this.targetId,
    required this.details,
  });

  final String id;
  final DateTime? createdAt;
  final String? actorId;
  final String actorName;
  final String actorEmail;

  /// administrator, expert, diver, or system.
  final String actorRole;
  final String action;
  final String module;
  final String description;

  /// success, failed, pending, approved, or rejected.
  final String status;
  final String? targetId;
  final Map<String, dynamic> details;

  factory ActivityLogEntry.fromRow(Map<String, dynamic> row) {
    final rawDetails = row['details'];
    return ActivityLogEntry(
      id: '${row['id'] ?? ''}',
      createdAt: DateTime.tryParse('${row['created_at'] ?? ''}')?.toLocal(),
      actorId: row['actor_id'] as String?,
      actorName: _text(row['actor_name'], fallback: 'System'),
      actorEmail: _text(row['actor_email']),
      actorRole: _text(row['actor_role'], fallback: 'system'),
      action: _text(row['action']),
      module: _text(row['module'], fallback: 'System'),
      description: _text(row['description']),
      status: _text(row['status'], fallback: 'success'),
      targetId: row['target_id'] as String?,
      details: rawDetails is Map
          ? Map<String, dynamic>.from(rawDetails)
          : const <String, dynamic>{},
    );
  }

  static String _text(Object? value, {String fallback = ''}) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  /// "Administrator", "Expert", "Diver", or "System".
  String get roleLabel => activityRoleLabel(actorRole);

  /// "Success", "Failed", "Pending", "Approved", or "Rejected".
  String get statusLabel =>
      status.isEmpty ? '' : status[0].toUpperCase() + status.substring(1);

  /// Readable description, falling back to the raw action name.
  String get summary => description.isNotEmpty
      ? description
      : action.replaceAll('_', ' ');
}

String activityRoleLabel(String role) => switch (role) {
      'administrator' => 'Administrator',
      'expert' => 'Expert',
      'diver' => 'Diver',
      _ => 'System',
    };

/// Filter values understood by public.search_activity_logs.
abstract final class ActivityLogFilters {
  static const roles = <String>['administrator', 'expert', 'diver', 'system'];
  static const modules = <String>[
    'Authentication',
    'Accounts',
    'Records',
    'Expert Review',
    'Site Levels',
    'Site Coverage',
    'System',
  ];
  static const statuses = <String>[
    'success',
    'failed',
    'pending',
    'approved',
    'rejected',
  ];
}

/// Search and filter options for one page of activity logs.
class ActivityLogQuery {
  const ActivityLogQuery({
    this.search = '',
    this.role,
    this.module,
    this.status,
    this.from,
    this.to,
    this.pageSize = 25,
    this.page = 0,
  });

  final String search;
  final String? role;
  final String? module;
  final String? status;

  /// Inclusive start of the date range (local time).
  final DateTime? from;

  /// Exclusive end of the date range (local time).
  final DateTime? to;
  final int pageSize;
  final int page;

  ActivityLogQuery copyWith({
    String? search,
    String? Function()? role,
    String? Function()? module,
    String? Function()? status,
    DateTime? Function()? from,
    DateTime? Function()? to,
    int? pageSize,
    int? page,
  }) =>
      ActivityLogQuery(
        search: search ?? this.search,
        role: role == null ? this.role : role(),
        module: module == null ? this.module : module(),
        status: status == null ? this.status : status(),
        from: from == null ? this.from : from(),
        to: to == null ? this.to : to(),
        pageSize: pageSize ?? this.pageSize,
        page: page ?? this.page,
      );

  Map<String, dynamic> toRpcParams() => <String, dynamic>{
        'search': search.trim().isEmpty ? null : search.trim(),
        'role_filter': role,
        'module_filter': module,
        'status_filter': status,
        'from_time': from?.toUtc().toIso8601String(),
        'to_time': to?.toUtc().toIso8601String(),
        'max_rows': pageSize,
        'skip_rows': page * pageSize,
      };
}

/// One page of results plus the total number of matching entries.
class ActivityLogPage {
  const ActivityLogPage({required this.entries, required this.totalCount});

  final List<ActivityLogEntry> entries;
  final int totalCount;

  static const empty =
      ActivityLogPage(entries: <ActivityLogEntry>[], totalCount: 0);

  factory ActivityLogPage.fromRows(List<dynamic> rows) {
    final entries = <ActivityLogEntry>[];
    var total = 0;
    for (final raw in rows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      entries.add(ActivityLogEntry.fromRow(row));
      final count = row['total_count'];
      if (count is num) total = count.toInt();
    }
    return ActivityLogPage(entries: entries, totalCount: total);
  }
}
