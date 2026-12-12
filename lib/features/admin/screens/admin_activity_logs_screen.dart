import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../models/activity_log.dart';
import '../../../services/activity_log_repository.dart';
import '../../../widgets/cots_loading_skeleton.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_dashboard_header.dart';
import '../widgets/admin_data_table.dart';

/// Loads one page of activity logs; replaced in tests.
typedef ActivityLogLoader = Future<ActivityLogPage> Function(
    ActivityLogQuery query);

/// Administrator-only Activity Logs / audit trail (capstone checklist I.4).
/// Read-only: entries are recorded automatically by the server and cannot be
/// edited or deleted from the app or the database.
class AdminActivityLogsScreen extends StatefulWidget {
  const AdminActivityLogsScreen({super.key, this.loader});

  final ActivityLogLoader? loader;

  @override
  State<AdminActivityLogsScreen> createState() =>
      _AdminActivityLogsScreenState();
}

class _AdminActivityLogsScreenState extends State<AdminActivityLogsScreen> {
  static const _allRoles = 'All Roles';
  static const _allModules = 'All Modules';
  static const _allStatuses = 'All Status';

  static const List<AdminDataTableColumn> _columns = [
    AdminDataTableColumn('Date & Time', 170),
    AdminDataTableColumn('User', 220),
    AdminDataTableColumn('Role', 130, headerAlign: TextAlign.center),
    AdminDataTableColumn('Module', 140),
    AdminDataTableColumn('Activity', 340),
    AdminDataTableColumn('Status', 110, headerAlign: TextAlign.center),
    AdminDataTableColumn('Details', 80, headerAlign: TextAlign.right),
  ];

  final _searchCtrl = TextEditingController();
  late final ActivityLogLoader _load =
      widget.loader ?? ActivityLogRepository().search;

  ActivityLogQuery _query = const ActivityLogQuery();
  ActivityLogPage? _result;
  Object? _error;
  bool _loading = true;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final request = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _load(_query);
      if (!mounted || request != _requestId) return;
      setState(() {
        _result = page;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _requestId) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _apply(ActivityLogQuery next) {
    _query = next;
    _fetch();
  }

  void _submitSearch() {
    FocusScope.of(context).unfocus();
    _apply(_query.copyWith(search: _searchCtrl.text, page: 0));
  }

  void _clearFilters() {
    _searchCtrl.clear();
    _apply(ActivityLogQuery(pageSize: _query.pageSize));
  }

  bool get _hasFilters =>
      _query.search.trim().isNotEmpty ||
      _query.role != null ||
      _query.module != null ||
      _query.status != null ||
      _query.from != null;

  Future<void> _pickDates() async {
    final now = DateTime.now();
    final initial = _query.from == null || _query.to == null
        ? null
        : DateTimeRange(
            start: _query.from!,
            end: _query.to!.subtract(const Duration(days: 1)),
          );
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: initial,
      helpText: 'Show activity between',
    );
    if (picked == null || !mounted) return;
    final from = DateTime(picked.start.year, picked.start.month, picked.start.day);
    final to = DateTime(picked.end.year, picked.end.month, picked.end.day)
        .add(const Duration(days: 1));
    _apply(_query.copyWith(from: () => from, to: () => to, page: 0));
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminDashboardHeader(
            title: 'Activity Logs',
            subtitle: 'Audit trail of sign-ins, account changes, submissions, '
                'reviews, and site coverage. Entries are recorded '
                'automatically and cannot be edited or deleted.',
            onRefreshTap: _fetch,
          ),
          const SizedBox(height: 18),
          _filterCard(),
          const SizedBox(height: 14),
          _body(),
        ],
      ),
    );
  }

  Widget _body() {
    final result = _result;
    if (_loading && result == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: CotsLoadingSkeleton(
          layout: CotsSkeletonLayout.table,
          label: 'Loading activity logs',
        ),
      );
    }
    if (_error != null) {
      return _card(
        child: Column(
          children: [
            const Icon(Icons.error_outline_rounded,
                color: AdminColors.statRed, size: 32),
            const SizedBox(height: 8),
            const Text('Could not load activity logs',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 6),
            Text(
              _friendlyError(_error!),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AdminColors.muted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _fetch,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    return _tableCard(result ?? ActivityLogPage.empty);
  }

  static String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('Administrator required') ||
        text.contains('device_verification_required')) {
      return 'Only a verified Administrator on a trusted device can view '
          'activity logs.';
    }
    if (text.contains('TimeoutException') ||
        text.contains('SocketException') ||
        text.contains('ClientException')) {
      return 'Check the internet connection and try again.';
    }
    return text;
  }

  Widget _filterCard() {
    return _card(
      child: LayoutBuilder(
        builder: (context, c) {
          final narrow = c.maxWidth < 900;
          double w(double wide) => narrow ? double.infinity : wide;
          final children = <Widget>[
            SizedBox(
              width: w(260),
              child: TextField(
                key: const Key('activity-log-search'),
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _submitSearch(),
                decoration: InputDecoration(
                  hintText: 'Search user, email, or activity...',
                  prefixIcon: IconButton(
                    onPressed: _submitSearch,
                    tooltip: 'Search activity logs',
                    icon: const Icon(Icons.search_rounded),
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF7F9FC),
                ),
              ),
            ),
            SizedBox(
              width: w(150),
              child: _dropdown(
                key: const Key('activity-log-role'),
                value: _query.role == null
                    ? _allRoles
                    : activityRoleLabel(_query.role!),
                options: [
                  _allRoles,
                  for (final r in ActivityLogFilters.roles) activityRoleLabel(r),
                ],
                onChanged: (label) {
                  final role = ActivityLogFilters.roles
                      .where((r) => activityRoleLabel(r) == label)
                      .firstOrNull;
                  _apply(_query.copyWith(role: () => role, page: 0));
                },
              ),
            ),
            SizedBox(
              width: w(170),
              child: _dropdown(
                key: const Key('activity-log-module'),
                value: _query.module ?? _allModules,
                options: [_allModules, ...ActivityLogFilters.modules],
                onChanged: (label) => _apply(_query.copyWith(
                    module: () => label == _allModules ? null : label,
                    page: 0)),
              ),
            ),
            SizedBox(
              width: w(140),
              child: _dropdown(
                key: const Key('activity-log-status'),
                value: _query.status == null
                    ? _allStatuses
                    : _capitalize(_query.status!),
                options: [
                  _allStatuses,
                  for (final s in ActivityLogFilters.statuses) _capitalize(s),
                ],
                onChanged: (label) => _apply(_query.copyWith(
                    status: () =>
                        label == _allStatuses ? null : label.toLowerCase(),
                    page: 0)),
              ),
            ),
            SizedBox(
              width: w(220),
              child: OutlinedButton.icon(
                onPressed: _pickDates,
                icon: const Icon(Icons.date_range_rounded, size: 18),
                label: Text(_dateLabel(), overflow: TextOverflow.ellipsis),
              ),
            ),
            if (_hasFilters)
              TextButton.icon(
                onPressed: _clearFilters,
                icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                label: const Text('Clear filters'),
              ),
          ];
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  children[i],
                ],
              ],
            );
          }
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          );
        },
      ),
    );
  }

  String _dateLabel() {
    final from = _query.from;
    final to = _query.to;
    if (from == null || to == null) return 'All dates';
    final f = DateFormat('MMM d, yyyy');
    final last = to.subtract(const Duration(days: 1));
    return from == last
        ? f.format(from)
        : '${f.format(from)} – ${f.format(last)}';
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  Widget _dropdown({
    required Key key,
    required String value,
    required List<String> options,
    required ValueChanged<String> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: key,
          value: value,
          isExpanded: true,
          items: options
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: (v) {
            if (v != null && v != value) onChanged(v);
          },
        ),
      ),
    );
  }

  Widget _tableCard(ActivityLogPage page) {
    final size = _query.pageSize;
    final pageCount = (page.totalCount / size).ceil().clamp(1, 1 << 30);
    final start = _query.page * size;
    final end = start + page.entries.length;
    final colMap = AdminDataTableColumn.widthsMap(_columns);
    return _card(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          AdminDataTableScrollArea(
            tableWidth: AdminDataTableColumn.totalWidth(_columns),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AdminDataTableHeader(columns: _columns),
                for (final entry in page.entries)
                  AdminDataTableClickableRow(
                    columnWidths: colMap,
                    onTap: () => _showDetails(entry),
                    cells: _cells(entry),
                  ),
              ],
            ),
          ),
          if (page.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(
                children: [
                  Icon(Icons.history_rounded,
                      size: 32, color: AdminColors.muted.withValues(alpha: 0.7)),
                  const SizedBox(height: 8),
                  Text(
                    _hasFilters
                        ? 'No activity matches these filters.'
                        : 'No activity has been recorded yet.',
                    style: const TextStyle(color: AdminColors.muted),
                  ),
                ],
              ),
            ),
          AdminDataTablePaginationBar(
            summaryText: page.entries.isEmpty
                ? 'Showing 0 entries'
                : 'Showing ${start + 1} to $end of ${page.totalCount} entries',
            pageIndex: _query.page.clamp(0, pageCount - 1),
            pageCount: pageCount,
            onPageSelected: (p) => _apply(_query.copyWith(page: p)),
            trailing: AdminDataTableRowsPerPage(
              value: size,
              options: const [10, 25, 50],
              onChanged: (v) =>
                  _apply(_query.copyWith(pageSize: v ?? 25, page: 0)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          ),
        ],
      ),
    );
  }

  static final _timeFormat = DateFormat('MMM d, yyyy h:mm a');

  List<TableCell> _cells(ActivityLogEntry e) {
    final roleColor = _roleColor(e.actorRole);
    final statusColor = _statusColor(e.status);
    return [
      AdminDataTableCells.text(
        e.createdAt == null ? '—' : _timeFormat.format(e.createdAt!),
        style: const TextStyle(fontSize: 12),
      ),
      AdminDataTableCells.cell(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(e.actorName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 12.5)),
            if (e.actorEmail.isNotEmpty)
              Text(e.actorEmail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 11, color: AdminColors.muted)),
          ],
        ),
      ),
      AdminDataTableCells.cell(
        align: TextAlign.center,
        child: AdminDataTableBadge(
          label: e.roleLabel,
          foreground: roleColor,
          background: roleColor.withValues(alpha: 0.12),
        ),
      ),
      AdminDataTableCells.text(e.module, style: const TextStyle(fontSize: 12)),
      AdminDataTableCells.text(e.summary, style: const TextStyle(fontSize: 12.5)),
      AdminDataTableCells.cell(
        align: TextAlign.center,
        child: AdminDataTableBadge(
          label: e.statusLabel,
          foreground: statusColor,
          background: statusColor.withValues(alpha: 0.14),
        ),
      ),
      AdminDataTableCells.cell(
        align: TextAlign.right,
        child: IconButton(
          tooltip: 'View details',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          onPressed: () => _showDetails(e),
          icon: Icon(Icons.visibility_outlined,
              size: 20, color: AdminColors.statBlue.withValues(alpha: 0.9)),
        ),
      ),
    ];
  }

  static Color _roleColor(String role) => switch (role) {
        'administrator' => const Color(0xFF6A1B9A),
        'expert' => AdminColors.statGreen,
        'diver' => AdminColors.statBlue,
        _ => AdminColors.muted,
      };

  static Color _statusColor(String status) => switch (status) {
        'failed' || 'rejected' => AdminColors.statRed,
        'pending' => AdminColors.statYellow,
        'approved' => AdminColors.statGreen,
        _ => AdminColors.statBlue,
      };

  void _showDetails(ActivityLogEntry e) {
    final details = e.details.isEmpty
        ? null
        : const JsonEncoder.withIndent('  ').convert(e.details);
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 110,
                child: Text(label,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AdminColors.muted,
                        fontSize: 12.5)),
              ),
              Expanded(
                child: SelectableText(value.isEmpty ? '—' : value,
                    style: const TextStyle(fontSize: 13)),
              ),
            ],
          ),
        );
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Activity details'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line('Date & time',
                    e.createdAt == null ? '' : _timeFormat.format(e.createdAt!)),
                line('User', e.actorName),
                line('Email', e.actorEmail),
                line('User ID', e.actorId ?? ''),
                line('Role', e.roleLabel),
                line('Module', e.module),
                line('Activity', e.summary),
                line('Action code', e.action),
                line('Status', e.statusLabel),
                line('Record ID', e.targetId ?? ''),
                line('Log ID', e.id),
                if (details != null) ...[
                  const SizedBox(height: 4),
                  const Text('Additional details',
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AdminColors.muted,
                          fontSize: 12.5)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F9FC),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(details,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12)),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  static Widget _card({required Widget child, EdgeInsetsGeometry? padding}) {
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 18,
              offset: const Offset(0, 6)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
