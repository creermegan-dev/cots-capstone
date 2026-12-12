import 'package:cots_monitor/features/admin/screens/admin_notifications_screen.dart';
import 'package:cots_monitor/features/user/notifications_screen.dart';
import 'package:cots_monitor/models/app_notification.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppNotification _notice(String id, String action,
        {bool read = false, String title = 'Notice'}) =>
    AppNotification.fromSupabase(<String, dynamic>{
      'id': id,
      'recipient_id': 'me',
      'read_at': read ? '2026-11-26T03:00:00Z' : null,
      'created_at': '2026-11-26T02:00:00Z',
      'workflow_events': <String, dynamic>{
        'action': action,
        'details': <String, dynamic>{'title': title, 'body': 'Body of $id'},
        'created_at': '2026-11-26T02:00:00Z',
      },
    });

void main() {
  test('activity-linked notices keep their type, title, and read state', () {
    final n = _notice('a', 'account_activated',
        title: 'Account activated', read: true);
    expect(n.type, 'account_activated');
    expect(n.title, 'Account activated');
    expect(n.isRead, isTrue);
    expect(_notice('b', 'device_trusted').isRead, isFalse);
  });

  testWidgets('Diver card can be marked read or unread without opening it',
      (tester) async {
    var opened = 0;
    var toggled = 0;
    Widget card(bool unread) => MaterialApp(
          home: Scaffold(
            body: NotificationCard(
              model: NotificationListItem(
                id: 'n1',
                title: 'Field verification approved',
                description: 'An Expert verified your account.',
                actionLabel: 'Account update',
                timeText: '9:00 AM',
                accent: Colors.green,
                iconBg: Colors.green.withValues(alpha: 0.1),
                icon: Icons.verified_outlined,
                category: NotificationCategory.forType('personnel_verified'),
                section: 'Today',
                unread: unread,
              ),
              onTap: () => opened++,
              onToggleRead: () => toggled++,
            ),
          ),
        );

    await tester.pumpWidget(card(true));
    expect(find.byTooltip('Mark as read'), findsOneWidget);
    await tester.tap(find.byTooltip('Mark as read'));
    await tester.pump();
    expect(toggled, 1);
    expect(opened, 0, reason: 'toggling must not open the notification');

    await tester.pumpWidget(card(false));
    expect(find.byTooltip('Mark as unread'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Admin and Expert list offers read/unread on every notice',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdminNotificationsScreen(
          notificationsStream: Stream.value([
            _notice('a', 'account_registered', title: 'New Diver registered'),
            _notice('b', 'account_activated',
                title: 'Account activated', read: true),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('New Diver registered'), findsOneWidget);
    expect(find.byTooltip('Mark as read'), findsOneWidget);
    expect(find.byTooltip('Mark as unread'), findsOneWidget);
    expect(find.byIcon(Icons.how_to_reg_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new notice appears as soon as the stream delivers it',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final first = [_notice('a', 'account_registered', title: 'First notice')];
    final second = [
      _notice('b', 'temporary_password_expired', title: 'Second notice'),
      ...first,
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdminNotificationsScreen(
          notificationsStream: Stream.fromIterable([first, second]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('First notice'), findsOneWidget);
    expect(find.text('Second notice'), findsOneWidget,
        reason: 'updates render without any refresh action');
  });
}
