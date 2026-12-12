import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../models/user_model.dart';
import '../../../services/admin_account_service.dart';
import '../../../services/personnel_repository.dart';
import '../models/admin_user_models.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_dashboard_header.dart';
import '../widgets/admin_add_user_dialog.dart';
import '../widgets/admin_data_table.dart';
import '../widgets/admin_user_profile_modal.dart';
import '../../../widgets/cots_loading_skeleton.dart';

class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({
    super.key,
    this.usersStream,
    this.createAccount,
    this.resendCredentials,
  });

  final Stream<List<UserModel>>? usersStream;

  /// Replaced in tests; defaults to the admin-create-user Edge Function.
  final CreateAccount? createAccount;
  final ResendCredentials? resendCredentials;

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  final _searchCtrl = TextEditingController();
  String _role = 'All Roles';
  String _org = 'All Organizations';
  String _status = 'All Status';
  int _page = 0;
  int _rowsPerPage = 10;

  /// Loaded once per refresh (not on every rebuild); [_reloadUsers] fetches
  /// the directory again after Add user, Resend, or the Refresh button.
  late Stream<List<UserModel>> _usersStream = _fetchUsers();

  Stream<List<UserModel>> _fetchUsers() =>
      widget.usersStream ?? PersonnelRepository.watchUsers();

  void _reloadUsers() {
    if (!mounted) return;
    setState(() => _usersStream = _fetchUsers());
  }

  static const List<AdminDataTableColumn> _tableColumns = [
    AdminDataTableColumn('User ID', 100),
    AdminDataTableColumn('Name', 200),
    AdminDataTableColumn('Email', 260),
    AdminDataTableColumn('Role', 200, headerAlign: TextAlign.center),
    AdminDataTableColumn('Organization', 180),
    AdminDataTableColumn('Status', 150, headerAlign: TextAlign.center),
    AdminDataTableColumn('Expert verification', 180),
    AdminDataTableColumn('Date Joined', 120),
    AdminDataTableColumn('Actions', 124, headerAlign: TextAlign.right),
  ];

  static const _roles = [
    'All Roles',
    'Administrator',
    'Marine Conservation Officer',
    'LGU Staff',
    'Researcher',
    'Volunteer',
    'Field Officer',
    'BFAR Staff',
  ];
  static const _orgs = [
    'All Organizations',
    'BFAR Region 7',
    'LGU Cebu City',
    'Marine Institute',
    'NGO ReefWatch',
    'DENR Region 7',
  ];
  static const _statuses = ['All Status', 'Active', 'Inactive'];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<AdminUserTableRow> _rowsFromUsers(List<UserModel> users) {
    return users
        .map(
          (user) => AdminUserTableRow(
            id: user.uid,
            name: user.fullName.isEmpty ? 'Unnamed user' : user.fullName,
            email: user.email,
            role: user.isAdmin
                ? 'Administrator'
                : user.isExpert
                    ? 'Expert'
                    : user.role,
            organization: user.organization,
            active: user.isActive,
            verificationStatus: user.isAdmin || user.isExpert
                ? 'Not applicable'
                : user.fieldPersonnelVerified
                    ? 'Verified'
                    : 'Awaiting verification',
            joined: user.createdAt == null
                ? 'Not available'
                : DateFormat('MMM d, yyyy').format(user.createdAt!),
            phone: user.phoneNumber,
            assignedArea: user.assignedArea,
            awaitingFirstSignIn: user.mustChangePassword,
            emailVerified: user.emailConfirmedAt != null,
            lastSignIn: user.lastSignInAt == null
                ? 'Never signed in'
                : DateFormat('MMM d, yyyy h:mm a')
                    .format(user.lastSignInAt!.toLocal()),
          ),
        )
        .toList();
  }

  List<AdminUserTableRow> _filtered(List<AdminUserTableRow> rows) {
    final q = _searchCtrl.text.trim().toLowerCase();
    return rows.where((r) {
      final byQ = q.isEmpty ||
          r.id.toLowerCase().contains(q) ||
          r.name.toLowerCase().contains(q) ||
          r.email.toLowerCase().contains(q) ||
          r.organization.toLowerCase().contains(q);
      final byR = _role == 'All Roles' || r.role == _role;
      final byO = _org == 'All Organizations' || r.organization == _org;
      final byS = _status == 'All Status' ||
          (_status == 'Active' && r.active) ||
          (_status == 'Inactive' && !r.active);
      return byQ && byR && byO && byS;
    }).toList();
  }

  void _submitSearch() {
    setState(() => _page = 0);
    FocusScope.of(context).unfocus();
  }

  void _openProfile(AdminUserTableRow row) {
    showAdminUserProfileDialog(context, AdminUserProfileData.fromTableRow(row));
  }

  Future<void> _addUser() async {
    final result = await showAdminAddUserDialog(
      context,
      create: widget.createAccount,
      resend: widget.resendCredentials,
    );
    if (!mounted || result == null) return;
    _reloadUsers();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(result.emailSent
            ? 'Account created. Temporary password emailed to ${result.email}.'
            : 'Account created, but the email was not sent. Use Resend on the user row.'),
      ),
    );
  }

  Future<void> _resendCredentials(AdminUserTableRow row) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final resend =
          widget.resendCredentials ?? AdminAccountService().resendCredentials;
      final result = await resend(row.id);
      if (!mounted) return;
      _reloadUsers();
      messenger.showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(result.emailSent
            ? 'New temporary password emailed to ${row.email}.'
            : (result.message ?? 'The email could not be sent. Try again.')),
      ));
    } catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('$error'),
      ));
    }
  }

  void _onUsersHeaderRefresh() {
    if (!mounted) return;
    _reloadUsers();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Users refreshed.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<UserModel>>(
      stream: _usersStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Could not load users: ${snapshot.error}'));
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: CotsLoadingSkeleton(
              layout: CotsSkeletonLayout.table,
              label: 'Loading registered users',
            ),
          );
        }
        return _buildUsers(_rowsFromUsers(snapshot.data!));
      },
    );
  }

  Widget _buildUsers(List<AdminUserTableRow> allRows) {
    final filtered = _filtered(allRows);
    final pageCount = (filtered.length / _rowsPerPage).ceil().clamp(1, 999);
    _page = _page.clamp(0, pageCount - 1);
    final start = _page * _rowsPerPage;
    final pageRows = filtered.skip(start).take(_rowsPerPage).toList();
    final end = pageRows.isEmpty ? 0 : start + pageRows.length;
    final displayTotal = filtered.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          const SizedBox(height: 18),
          _statRow(allRows),
          const SizedBox(height: 18),
          _filterCard(),
          const SizedBox(height: 14),
          _tableCard(pageRows, start, end, displayTotal, pageCount),
          const SizedBox(height: 20),
          _bottomInfo(),
        ],
      ),
    );
  }

  Widget _header() {
    return AdminDashboardHeader(
      title: 'Users',
      subtitle:
          'Account directory and personnel verification status. Add Diver accounts here; verification decisions belong to Experts.',
      onRefreshTap: _onUsersHeaderRefresh,
    );
  }

  Widget _statRow(List<AdminUserTableRow> rows) {
    final active = rows.where((row) => row.active).length;
    final inactive = rows.length - active;
    final roles =
        rows.map((row) => row.role).where((r) => r.isNotEmpty).toSet().length;
    final specs = [
      _UserStatSpec(Icons.groups_outlined, 'Total Users', '${rows.length}',
          'All registered users', AdminColors.statBlue),
      _UserStatSpec(Icons.verified_user_outlined, 'Active Users', '$active',
          'Enabled accounts', AdminColors.statGreen),
      _UserStatSpec(Icons.person_off_outlined, 'Inactive Users', '$inactive',
          'Disabled accounts', AdminColors.statYellow),
      _UserStatSpec(Icons.admin_panel_settings_outlined, 'Roles', '$roles',
          'User roles defined', AdminColors.statPurple),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 1100) {
          final w = c.maxWidth < 520 ? c.maxWidth : (c.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: specs
                .map((s) => SizedBox(width: w, child: _UserStatCard(spec: s)))
                .toList(),
          );
        }
        return Row(
          children: [
            for (var i = 0; i < specs.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: _UserStatCard(spec: specs[i])),
            ],
          ],
        );
      },
    );
  }

  Widget _filterCard() {
    return _card(
      child: LayoutBuilder(
        builder: (context, c) {
          final narrow = c.maxWidth < 900;
          final children = <Widget>[
            SizedBox(
              width: narrow ? double.infinity : 240,
              child: TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() => _page = 0),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _submitSearch(),
                decoration: InputDecoration(
                  hintText: 'Search users...',
                  prefixIcon: IconButton(
                    onPressed: _submitSearch,
                    tooltip: 'Search users',
                    icon: const Icon(Icons.search_rounded),
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF7F9FC),
                ),
              ),
            ),
            SizedBox(
              width: narrow ? double.infinity : 160,
              child: _dropdownShell(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _role,
                    isExpanded: true,
                    items: _roles
                        .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                        .toList(),
                    onChanged: (v) => setState(() {
                      _role = v ?? 'All Roles';
                      _page = 0;
                    }),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: narrow ? double.infinity : 190,
              child: _dropdownShell(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _org,
                    isExpanded: true,
                    items: _orgs
                        .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                        .toList(),
                    onChanged: (v) => setState(() {
                      _org = v ?? 'All Organizations';
                      _page = 0;
                    }),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: narrow ? double.infinity : 140,
              child: _dropdownShell(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _status,
                    isExpanded: true,
                    items: _statuses
                        .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                        .toList(),
                    onChanged: (v) => setState(() {
                      _status = v ?? 'All Status';
                      _page = 0;
                    }),
                  ),
                ),
              ),
            ),
            IconButton(
              onPressed: () => setState(() => _page = 0),
              icon: const Icon(Icons.filter_list_rounded),
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFFF7F9FC),
                foregroundColor: AdminColors.headerTitle,
                padding: const EdgeInsets.all(12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
            FilledButton.icon(
              key: const Key('add-user'),
              onPressed: _addUser,
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
              label: const Text('Add user'),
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
              children: children);
        },
      ),
    );
  }

  Widget _dropdownShell({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
      ),
      child: child,
    );
  }

  Widget _tableCard(List<AdminUserTableRow> pageRows, int start, int end,
      int displayTotal, int pageCount) {
    final colMap = AdminDataTableColumn.widthsMap(_tableColumns);
    final tableW = AdminDataTableColumn.totalWidth(_tableColumns);
    return _card(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminDataTableScrollArea(
            tableWidth: tableW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AdminDataTableHeader(columns: _tableColumns),
                for (final r in pageRows)
                  AdminDataTableClickableRow(
                    columnWidths: colMap,
                    onTap: () => _openProfile(r),
                    cells: _userRowCells(r),
                  ),
              ],
            ),
          ),
          AdminDataTablePaginationBar(
            summaryText: pageRows.isEmpty
                ? 'No users match your filters.'
                : 'Showing ${start + 1} to $end of $displayTotal users',
            pageIndex: _page,
            pageCount: pageCount,
            onPageSelected: (p) => setState(() => _page = p),
            trailing: AdminDataTableRowsPerPage(
              value: _rowsPerPage,
              onChanged: (v) => setState(() {
                _rowsPerPage = v ?? 10;
                _page = 0;
              }),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          ),
        ],
      ),
    );
  }

  List<TableCell> _userRowCells(AdminUserTableRow r) {
    final rc = adminUserRoleColor(r.role);
    return [
      AdminDataTableCells.text(r.id,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
      AdminDataTableCells.cell(
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: rc.withValues(alpha: 0.18),
              child: Text(r.initials,
                  style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700, color: rc)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                r.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12.5,
                  color: AdminColors.statBlue,
                  decoration: TextDecoration.underline,
                  decorationColor: AdminColors.statBlue,
                ),
              ),
            ),
          ],
        ),
      ),
      AdminDataTableCells.text(r.email,
          style: TextStyle(
              fontSize: 12.5,
              color: AdminColors.headerTitle.withValues(alpha: 0.88))),
      AdminDataTableCells.cell(
        align: TextAlign.center,
        child: AdminDataTableBadge(
            label: r.role,
            foreground: rc,
            background: rc.withValues(alpha: 0.12)),
      ),
      AdminDataTableCells.text(r.organization,
          style: const TextStyle(fontSize: 12)),
      AdminDataTableCells.cell(
        align: TextAlign.center,
        child: r.awaitingFirstSignIn
            ? Tooltip(
                message: 'Created by the Administrator. Waiting for the '
                    'person to sign in and set their own password.',
                child: AdminDataTableBadge(
                  label: 'Pending setup',
                  foreground: AdminColors.statYellow,
                  background: AdminColors.statYellow.withValues(alpha: 0.16),
                ),
              )
            : AdminDataTableBadge(
                label: r.active ? 'Active' : 'Inactive',
                foreground:
                    r.active ? AdminColors.statGreen : AdminColors.statRed,
                background:
                    (r.active ? AdminColors.statGreen : AdminColors.statRed)
                        .withValues(alpha: 0.14),
              ),
      ),
      AdminDataTableCells.text(r.verificationStatus),
      AdminDataTableCells.text(r.joined,
          style: TextStyle(
              fontSize: 12, color: AdminColors.muted.withValues(alpha: 0.95))),
      AdminDataTableCells.cell(
        align: TextAlign.right,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (r.awaitingFirstSignIn)
              IconButton(
                tooltip: 'Resend temporary password',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: () => _resendCredentials(r),
                icon: Icon(Icons.forward_to_inbox_outlined,
                    size: 20,
                    color: AdminColors.statYellow.withValues(alpha: 0.95)),
              ),
            IconButton(
              tooltip: 'View',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => _openProfile(r),
              icon: Icon(Icons.visibility_outlined,
                  size: 20, color: AdminColors.statBlue.withValues(alpha: 0.9)),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _bottomInfo() {
    return LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 960;
        final left = _card(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded,
                  color: AdminColors.statBlue.withValues(alpha: 0.85)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('About user roles & organizations',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14)),
                    const SizedBox(height: 8),
                    Text(
                      'Roles define the level of access and permissions in the system.\n\n'
                      'Organizations help group users by their affiliation or agency.',
                      style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color:
                              AdminColors.headerTitle.withValues(alpha: 0.88)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        final right = _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Role legend',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              const SizedBox(height: 10),
              _legendLine(const Color(0xFF6A1B9A), 'Administrator',
                  'System oversight and technical preferences'),
              _legendLine(
                  AdminColors.statBlue,
                  'Marine Conservation Officer / Field Officer',
                  'Field monitoring and submission access'),
              _legendLine(AdminColors.statGreen, 'LGU Staff / BFAR Staff',
                  'Data submission and monitoring access'),
              _legendLine(const Color(0xFFF57C00), 'Researcher',
                  'View and analyze data'),
              _legendLine(AdminColors.statRed, 'Volunteer',
                  'Limited access for data submission'),
              _legendLine(AdminColors.muted, 'Other', 'Custom access level'),
            ],
          ),
        );
        if (narrow) {
          return Column(children: [left, const SizedBox(height: 14), right]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 14),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  Widget _legendLine(Color dot, String title, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: AdminColors.headerTitle.withValues(alpha: 0.88),
                    decoration: TextDecoration.none),
                children: [
                  TextSpan(
                      text: '$title — ',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(
                      text: text,
                      style: const TextStyle(fontWeight: FontWeight.w500)),
                ],
              ),
            ),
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
      child: child,
    );
  }
}

class _UserStatSpec {
  const _UserStatSpec(
      this.icon, this.title, this.value, this.subtitle, this.color);
  final IconData icon;
  final String title;
  final String value;
  final String subtitle;
  final Color color;
}

class _UserStatCard extends StatefulWidget {
  const _UserStatCard({required this.spec});
  final _UserStatSpec spec;

  @override
  State<_UserStatCard> createState() => _UserStatCardState();
}

class _UserStatCardState extends State<_UserStatCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.spec;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: _hover ? 0.1 : 0.06),
              blurRadius: _hover ? 22 : 16,
              offset: Offset(0, _hover ? 8 : 5),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                  color: s.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(s.icon, color: s.color, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                          color: AdminColors.headerTitle)),
                  Text(s.value,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 24,
                          color: AdminColors.headerTitle)),
                  Text(s.subtitle,
                      style: TextStyle(
                          fontSize: 11,
                          color: AdminColors.muted.withValues(alpha: 0.9))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
