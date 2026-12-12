import 'package:cots_monitor/features/admin/screens/admin_users_screen.dart';
import 'package:cots_monitor/features/admin/widgets/admin_add_user_dialog.dart';
import 'package:cots_monitor/features/auth/force_password_change_screen.dart';
import 'package:cots_monitor/models/account_status.dart';
import 'package:cots_monitor/models/user_model.dart';
import 'package:cots_monitor/services/admin_account_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void _desktop(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _dialogHost({
  required CreateAccount create,
  required ResendCredentials resend,
}) =>
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showAdminAddUserDialog(context, create: create, resend: resend),
            child: const Text('open'),
          ),
        ),
      ),
    );

AdminAccountResult _sent(String email) => AdminAccountResult(
      userId: 'new-user',
      email: email,
      emailSent: true,
      expiresAt: DateTime(2026, 11, 29, 15, 15),
    );

void main() {
  group('Add user dialog', () {
    testWidgets('validates before contacting the server', (tester) async {
      _desktop(tester);
      var calls = 0;
      await tester.pumpWidget(_dialogHost(
        create: (_) async {
          calls++;
          return _sent('x');
        },
        resend: (_) async => _sent('x'),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('create-account')));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text("Enter the person's full name"), findsOneWidget);
      expect(find.text('Enter a valid email address'), findsOneWidget);
    });

    testWidgets('creates the account and confirms the email', (tester) async {
      _desktop(tester);
      NewAccountRequest? sent;
      await tester.pumpWidget(_dialogHost(
        create: (request) async {
          sent = request;
          return _sent(request.email.trim());
        },
        resend: (_) async => _sent('x'),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('new-user-name')), 'Ana Cruz');
      await tester.enterText(
          find.byKey(const Key('new-user-email')), ' ana@example.invalid ');
      await tester.tap(find.byKey(const Key('create-account')));
      await tester.pumpAndSettle();

      expect(sent?.toBody()['email'], 'ana@example.invalid');
      expect(sent?.toBody()['action'], 'create');
      expect(find.text('Account created'), findsOneWidget);
      expect(find.text('Temporary password emailed to ana@example.invalid.'),
          findsOneWidget);
      expect(find.byKey(const Key('resend-credentials')), findsNothing);
    });

    testWidgets('offers Resend when the email fails', (tester) async {
      _desktop(tester);
      final resent = <String>[];
      await tester.pumpWidget(_dialogHost(
        create: (request) async => const AdminAccountResult(
          userId: 'new-user',
          email: 'ana@example.invalid',
          emailSent: false,
          message: 'The email could not be sent.',
        ),
        resend: (id) async {
          resent.add(id);
          return _sent('ana@example.invalid');
        },
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('new-user-name')), 'Ana Cruz');
      await tester.enterText(
          find.byKey(const Key('new-user-email')), 'ana@example.invalid');
      await tester.tap(find.byKey(const Key('create-account')));
      await tester.pumpAndSettle();

      expect(find.text('The account is ready, but the email was not sent.'),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('resend-credentials')));
      await tester.pumpAndSettle();
      expect(resent, ['new-user']);
      expect(find.text('Temporary password emailed to ana@example.invalid.'),
          findsOneWidget);
    });

    testWidgets('shows server refusals', (tester) async {
      _desktop(tester);
      await tester.pumpWidget(_dialogHost(
        create: (_) async => throw const AdminAccountException(
            'An account with this email already exists.',
            statusCode: 409),
        resend: (_) async => _sent('x'),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('new-user-name')), 'Ana Cruz');
      await tester.enterText(
          find.byKey(const Key('new-user-email')), 'ana@example.invalid');
      await tester.tap(find.byKey(const Key('create-account')));
      await tester.pumpAndSettle();
      expect(find.text('An account with this email already exists.'),
          findsOneWidget);
      expect(find.text('Add user'), findsOneWidget, reason: 'form stays open');
    });
  });

  testWidgets('Users list marks pending accounts and can resend',
      (tester) async {
    _desktop(tester);
    final resent = <String>[];
    final users = [
      UserModel.fromSupabaseProfile({
        'id': 'pending',
        'full_name': 'New Diver',
        'active': true,
        'must_change_password': true,
      }, email: 'new@example.invalid'),
      UserModel.fromSupabaseProfile({
        'id': 'ready',
        'full_name': 'Ready Diver',
        'active': true,
      }, email: 'ready@example.invalid'),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdminUsersScreen(
          usersStream: Stream.value(users),
          resendCredentials: (id) async {
            resent.add(id);
            return _sent('new@example.invalid');
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('add-user')), findsOneWidget);
    expect(find.text('Pending setup'), findsOneWidget);
    expect(find.byTooltip('Resend temporary password'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Resend temporary password'));
    await tester.tap(find.byTooltip('Resend temporary password'));
    await tester.pumpAndSettle();
    expect(resent, ['pending']);
    expect(find.text('New temporary password emailed to new@example.invalid.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('User Profile shows real email and sign-in details',
      (tester) async {
    _desktop(tester);
    final users = [
      UserModel.fromSupabaseProfile({
        'id': 'verified',
        'full_name': 'Verified Diver',
        'active': true,
        'email_confirmed_at': '2026-11-20T01:00:00Z',
        'last_sign_in_at': '2026-11-26T05:30:00Z',
      }, email: 'verified@example.invalid'),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: AdminUsersScreen(usersStream: Stream.value(users))),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('View').first);
    await tester.tap(find.byTooltip('View').first);
    await tester.pumpAndSettle();

    expect(find.text('Verified'), findsWidgets);
    expect(find.text('Not verified'), findsNothing);
    expect(find.text('Email code required'), findsOneWidget);
    expect(find.text('Never signed in'), findsNothing);
    expect(find.textContaining('Nov 26, 2026'), findsWidgets);
    expect(find.text('Login IP address'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('new password rules', () {
    String? check(String v) =>
        ForcePasswordChangeScreen.validateNewPassword(v, 'Temp-Pass-42');
    expect(check('Short1'), isNotNull);
    expect(check('NewPass123'), isNotNull, reason: 'Supabase needs 12+');
    expect(check('onlylettersnodigits'), isNotNull);
    expect(check('123456789012'), isNotNull);
    expect(check('Temp-Pass-42'), isNotNull);
    expect(check('NewPassword123'), isNull);
  });

  test('account status parses the server response', () {
    final status = AccountStatus.fromJson(<String, dynamic>{
      'protocol_version': 2,
      'completion_state': 'replacement_required',
      'issuance_id': '00000000-0000-4000-8000-000000000031',
      'must_change_password': true,
      'temporary_password_expires_at': '2026-11-29T07:15:00Z',
      'temporary_password_expired': false,
    });
    expect(status.mustChangePassword, isTrue);
    expect(status.temporaryPasswordExpiresAt?.toUtc(),
        DateTime.utc(2026, 11, 29, 7, 15));
    expect(AccountStatus.fromJson(null).mustChangePassword, isTrue);
    expect(AccountStatus.fromJson(null).available, isFalse);
    final complete = <String, dynamic>{
      'protocol_version': 2,
      'must_change_password': false,
      'temporary_password_expired': false,
      'completion_state': 'completed',
      'issuance_id': null,
      'temporary_password_expires_at': null,
    };
    expect(AccountStatus.fromJson(complete).completed, isTrue);
    expect(
        AccountStatus.fromJson(
            {...complete, 'temporary_password_expired': true}).completed,
        isFalse);
    expect(
        AccountStatus.fromJson({...complete}..remove('issuance_id')).completed,
        isFalse);
    expect(
        AccountStatus.fromJson(
                {...complete, 'temporary_password_expires_at': 'invalid'})
            .completed,
        isFalse);
    for (final malformed in [
      <String, dynamic>{},
      {'must_change_password': false},
      {
        'must_change_password': false,
        'temporary_password_expired': false,
        'completion_state': 'ready_to_complete'
      }
    ]) {
      expect(AccountStatus.fromJson(malformed).completed, isFalse);
      expect(AccountStatus.fromJson(malformed).mustChangePassword, isTrue);
    }
    expect(
        UserModel.fromSupabaseProfile({'id': 'x', 'must_change_password': true},
                email: '')
            .mustChangePassword,
        isTrue);
  });

  test('server response parsing', () {
    final result = AdminAccountService.parseResult(<String, dynamic>{
      'user_id': 'u1',
      'email': 'a@example.invalid',
      'email_sent': true,
      'expires_at': '2026-11-29T07:15:00Z',
    });
    expect(result.userId, 'u1');
    expect(result.emailSent, isTrue);
    expect(result.expiresAt, isNotNull);
  });
}
