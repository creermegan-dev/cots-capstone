import 'package:cots_monitor/features/admin/layout/admin_nav_entries.dart';
import 'package:cots_monitor/features/admin/models/admin_nav_models.dart';
import 'package:cots_monitor/features/admin/screens/admin_activity_logs_screen.dart';
import 'package:cots_monitor/models/activity_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _row(int n,
        {String role = 'diver',
        String module = 'Authentication',
        String status = 'success',
        String description = 'Signed in',
        int total = 2}) =>
    <String, dynamic>{
      'id': '00000000-0000-4000-8000-00000000000$n',
      'created_at': '2026-11-26T03:0$n:00Z',
      'actor_id': '00000000-0000-4000-8000-0000000000a$n',
      'actor_name': 'Diver $n',
      'actor_email': 'diver$n@example.invalid',
      'actor_role': role,
      'action': 'login',
      'module': module,
      'description': description,
      'status': status,
      'target_id': null,
      'details': <String, dynamic>{'platform': 'android'},
      'total_count': total,
    };

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Admin screens are laid out for desktop and tablet widths.
void _useDesktopSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('ActivityLogPage', () {
    test('parses rows and total count', () {
      final page = ActivityLogPage.fromRows(
          [_row(1), _row(2, role: 'expert', status: 'rejected')]);
      expect(page.totalCount, 2);
      expect(page.entries, hasLength(2));
      expect(page.entries.first.roleLabel, 'Diver');
      expect(page.entries.last.roleLabel, 'Expert');
      expect(page.entries.last.statusLabel, 'Rejected');
      expect(page.entries.first.details['platform'], 'android');
    });

    test('missing names fall back to System', () {
      final entry = ActivityLogEntry.fromRow(<String, dynamic>{
        'id': 'x',
        'action': 'capture_finalized',
      });
      expect(entry.actorName, 'System');
      expect(entry.roleLabel, 'System');
      expect(entry.summary, 'capture finalized');
    });
  });

  test('query sends filters and paging to the server', () {
    final params = ActivityLogQuery(
      search: '  signed  ',
      role: 'expert',
      module: 'Accounts',
      status: 'failed',
      from: DateTime.utc(2026, 11, 1),
      to: DateTime.utc(2026, 11, 2),
      pageSize: 10,
      page: 2,
    ).toRpcParams();
    expect(params['search'], 'signed');
    expect(params['role_filter'], 'expert');
    expect(params['module_filter'], 'Accounts');
    expect(params['status_filter'], 'failed');
    expect(params['from_time'], '2026-11-01T00:00:00.000Z');
    expect(params['max_rows'], 10);
    expect(params['skip_rows'], 20);
    expect(const ActivityLogQuery(search: ' ').toRpcParams()['search'], isNull);
  });

  test('Activity Logs is in the Administrator navigation', () {
    final item = kAdminNavEntries
        .whereType<AdminNavItemData>()
        .firstWhere((e) => e.label == 'Activity Logs');
    expect(kAdminShellPageTitles[item.index], 'Activity Logs');
  });

  testWidgets('shows entries and searches on the server', (tester) async {
    _useDesktopSize(tester);
    final queries = <ActivityLogQuery>[];
    await tester.pumpWidget(_host(AdminActivityLogsScreen(
      loader: (q) async {
        queries.add(q);
        return ActivityLogPage.fromRows([_row(1), _row(2)]);
      },
    )));
    await tester.pumpAndSettle();

    expect(find.text('Diver 1'), findsOneWidget);
    expect(find.text('Signed in'), findsNWidgets(2));
    expect(find.text('Showing 1 to 2 of 2 entries'), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('activity-log-search')), 'diver2');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(queries.last.search, 'diver2');
    expect(queries.last.page, 0);
  });

  testWidgets('filtering by module asks the server again', (tester) async {
    _useDesktopSize(tester);
    final queries = <ActivityLogQuery>[];
    await tester.pumpWidget(_host(AdminActivityLogsScreen(
      loader: (q) async {
        queries.add(q);
        return ActivityLogPage.fromRows([_row(1, total: 1)]);
      },
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('activity-log-module')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accounts').last);
    await tester.pumpAndSettle();

    expect(queries.last.module, 'Accounts');
    expect(find.text('Clear filters'), findsOneWidget);
  });

  testWidgets('details dialog shows the full entry', (tester) async {
    _useDesktopSize(tester);
    await tester.pumpWidget(_host(AdminActivityLogsScreen(
      loader: (_) async => ActivityLogPage.fromRows([_row(1, total: 1)]),
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('View details'));
    await tester.pumpAndSettle();
    expect(find.text('Activity details'), findsOneWidget);
    expect(find.text('diver1@example.invalid'), findsWidgets);
    expect(find.textContaining('"platform": "android"'), findsOneWidget);
  });

  testWidgets('errors show a retry button instead of an empty list',
      (tester) async {
    _useDesktopSize(tester);
    var calls = 0;
    await tester.pumpWidget(_host(AdminActivityLogsScreen(
      loader: (_) async {
        calls++;
        if (calls == 1) throw StateError('Administrator required');
        return ActivityLogPage.empty;
      },
    )));
    await tester.pumpAndSettle();

    expect(find.text('Could not load activity logs'), findsOneWidget);
    expect(find.textContaining('verified Administrator'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('No activity has been recorded yet.'), findsOneWidget);
  });
}
