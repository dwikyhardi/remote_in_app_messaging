import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_app/editor/message_editor.dart';
import 'package:iam_dashboard_app/preview/phone_panel.dart';
import 'package:iam_dashboard_app/widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'helpers.dart';

/// Stands in for the editor's own announcement of unsaved changes.
void _makeDirty(WidgetTester tester) {
  final route = ModalRoute.of(tester.element(find.byType(MessageEditor)))!;
  final entry = _Unsaved();
  route.registerPopEntry(entry);
  addTearDown(entry.canPopNotifier.dispose);
}

class _Unsaved implements PopEntry<Object?> {
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  @override
  void onPopInvoked(bool didPop) {}

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {}
}

void main() {
  testWidgets('setup, then the first app', (tester) async {
    final server = FakeServer(user: null, setupRequired: true);
    await tester.open(server, '/');
    expect(find.text('Welcome'), findsOneWidget);

    await tester.type('Setup code', FakeServer.setupToken);
    await tester.type('User name', 'kim');
    await tester.type('New password', 'short');
    await tester.type('New password again', 'other');
    await tester.tapText('Create account');
    expect(find.text('Use 12 to 256 characters.'), findsOneWidget);
    expect(find.text('The two passwords differ.'), findsOneWidget);

    await tester.type('New password', FakeServer.password);
    await tester.type('New password again', FakeServer.password);
    await tester.tapText('Create account');
    expect(find.textContaining('Add your first app'), findsOneWidget);

    await tester.tapText('Add an app');
    await tester.type('App name', 'My Shop');
    expect(find.text('my-shop'), findsOneWidget);
    await tester.type('Environments', 'Staging, Production');
    await tester.tapText('Add');
    expect(server.apps.single.slug, 'my-shop');
    expect(server.apps.single.envs.keys, ['staging', 'production']);
    expect(find.text('My Shop / Staging'), findsOneWidget);
    expect(find.textContaining('There are no messages yet'), findsOneWidget);
  });

  testWidgets('two environments cannot get the same short name', (
    tester,
  ) async {
    final server = FakeServer();
    await tester.open(server, '/');
    await tester.tapText('Add an app');
    await tester.type('App name', 'My Shop');
    await tester.type('Environments', 'Staging EU, Staging-EU, Production');
    await tester.tapText('Add');
    expect(
      find.textContaining('"Staging EU" and "Staging-EU"'),
      findsOneWidget,
    );
    expect(server.apps, isEmpty);
    await tester.type('Environments', ', ,');
    await tester.tapText('Add');
    expect(server.log, isNot(contains('POST /api/apps')));
  });

  testWidgets('login keeps the typed address', (tester) async {
    final server = FakeServer.withShop()..user = null;
    await tester.open(server, '$shop/publish');
    await tester.type('User name', 'sam');
    await tester.type('Password', 'wrong');
    await tester.tapText('Log in');
    expect(
      find.text('The user name or the password is wrong.'),
      findsOneWidget,
    );
    expect(find.text('sam'), findsOneWidget, reason: 'what was typed stays');

    await tester.type('Password', FakeServer.password);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('nothing to publish yet'), findsOneWidget);
  });

  testWidgets('password fields work with password managers', (tester) async {
    await tester.open(FakeServer(user: null), '/');
    expect(find.byType(AutofillGroup), findsOneWidget);
    final hints = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((field) => field.autofillHints!.single);
    expect(hints, [AutofillHints.username, AutofillHints.password]);
  });

  testWidgets('a login that ends keeps unsaved edits', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages/promo');
    _makeDirty(tester);
    final editor = tester.state(find.byType(MessageEditor));
    server.user = null;
    await expectLater(
      tester
          .widget<MessageEditor>(find.byType(MessageEditor))
          .onSave(message('promo', title: 'New')),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          'Your login had ended. Save again.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('You were logged out'), findsOneWidget);
    expect(find.byType(PhonePanel), findsNothing);

    await tester.type('User name', 'sam');
    await tester.type('Password', FakeServer.password);
    await tester.tapText('Log in');
    expect(tester.state(find.byType(MessageEditor)), same(editor));
    expect(find.byType(PhonePanel), findsOneWidget);
    await tester
        .widget<MessageEditor>(find.byType(MessageEditor))
        .onSave(message('promo', title: 'New'));
    expect(
      server.production.messages.single.json,
      message('promo', title: 'New'),
    );
  });

  testWidgets('leaving unsaved changes asks first', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages');
    final addressBar = watchAddressBar(tester);
    await tester.tapText('Title of promo');
    expect(addressBar.last, '$shop/messages/promo');

    _makeDirty(tester);
    // The browser's back button.
    await tester.browseTo('$shop/messages');
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tester.tapText('Stay');
    expect(find.byType(MessageEditor), findsOneWidget);
    expect(addressBar.last, '$shop/messages/promo', reason: 'put back');

    await tester.tapText('History');
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tester.tapText('Leave without saving');
    expect(find.byType(MessageEditor), findsNothing);
    expect(addressBar.last, '$shop/history');
  });

  testWidgets('back works without unsaved changes', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages/promo');
    expect(find.byType(MessageEditor), findsOneWidget);
    await tester.browseTo('$shop/messages');
    expect(find.byType(MessageEditor), findsNothing);
    expect(find.text('Title of promo'), findsOneWidget);
  });

  testWidgets('errors can be retried', (tester) async {
    final server = FakeServer.withShop()..isOffline = true;
    await tester.open(server, '$shop/messages');
    expect(find.textContaining('cannot be reached'), findsOneWidget);
    server.isOffline = false;
    await tester.tapText('Try again');
    expect(find.textContaining('There are no messages yet'), findsOneWidget);

    server.isOffline = true;
    await tester.tapText('History');
    expect(find.textContaining('cannot be reached'), findsOneWidget);
    server.isOffline = false;
    await tester.tapText('Try again');
    expect(find.textContaining('Nothing is published yet'), findsOneWidget);
  });

  testWidgets('an environment that does not exist', (tester) async {
    await tester.open(FakeServer.withShop(), '/shop/old/messages');
    expect(find.textContaining('There is no environment'), findsOneWidget);
    await tester.tapText('Show all apps');
    expect(find.text('Your apps'), findsOneWidget);
  });

  testWidgets('switching environments keeps the page', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    server.apps.single.envs['staging'] = FakeEnv('Staging')
      ..add({
        ...message('only-staging'),
        'targeting': {
          'envs': ['production'],
        },
      });
    String person() => tester
        .widget<TextField>(find.widgetWithText(TextField, 'Environment'))
        .controller!
        .text;
    await tester.open(server, '$shop/check');
    expect(person(), 'production');
    await tester.tap(find.byTooltip('Change app or environment'));
    await tester.pumpAndSettle();
    await tester.tapText('Shop / Staging');
    expect(server.log, contains('GET /api/apps/shop/envs/staging/draft'));
    expect(find.text('Who sees it'), findsNWidgets(2));
    expect(person(), 'staging');
  });

  testWidgets('changing the password and logging out', (tester) async {
    final server = FakeServer.withShop();
    await tester.open(server, '/');
    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    await tester.tapText('Change password');
    await tester.type('Current password', 'wrong one');
    await tester.type('New password', 'another good password');
    await tester.type('New password again', 'another good password');
    await tester.tapText('Change password');
    expect(find.text('The current password is wrong.'), findsOneWidget);
    await tester.type('Current password', FakeServer.password);
    await tester.tapText('Change password');
    expect(find.text('Your password is changed.'), findsOneWidget);

    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    await tester.tapText('Log out');
    expect(server.user, isNull);
    expect(find.text('Log in'), findsWidgets);
    expect(find.text('Your apps'), findsNothing);
  });

  group('every page fits', () {
    for (final (name, size, scale) in [
      ('a 360 px phone', const Size(360, 800), 1.0),
      ('a 360 px phone with double text size', const Size(360, 800), 2.0),
      ('a desktop with double text size', const Size(1280, 800), 2.0),
    ]) {
      testWidgets(name, (tester) async {
        final server = FakeServer.withShop();
        final env = server.production
          ..keys = {'main': 'demo-project'}
          ..add(message('promo', extra: {'endAt': '2030-01-01T00:00:00Z'}))
          ..add(message('old'))
          ..publish(note: 'First version')
          ..remoteSettings = {'key': 'main', 'parameter': 'in_app_messages'};
        env.messages.removeLast();
        env
          ..add(
            message(
              'a-message-with-quite-a-long-id-and-a-long-title',
              title: 'A title that goes on for longer than one line of a phone',
              extra: {'enabled': 'yes'},
            ),
          )
          ..find('promo').json = message('promo', title: 'Changed')
          ..publish()
          ..tokens.add({
            'id': 1,
            'name': 'Android',
            'createdAt': '2026-12-01T08:00:00Z',
          });
        env.versions.removeLast();
        for (final page in [
          '/',
          '$shop/messages',
          '$shop/messages/new',
          '$shop/messages/nothing',
          '$shop/messages/promo',
          '$shop/check',
          '$shop/publish',
          '$shop/history',
          '$shop/history/1',
          '$shop/delivery',
          '$shop/settings',
        ]) {
          await tester.open(server, page, size: size, textScale: scale);
          expect(tester.takeException(), isNull, reason: page);
        }
        server.user = null;
        await tester.open(server, '/', size: size, textScale: scale);
        expect(find.text('Log in'), findsWidgets);
        expect(tester.takeException(), isNull, reason: 'login');
      });
    }
  });

  testWidgets('a short page starts at the top', (tester) async {
    await tester.open(FakeServer.withShop(), '$shop/publish');
    final heading = find.descendant(
      of: find.byType(PageHeader),
      matching: find.text('Publish'),
    );
    expect(tester.getTopLeft(heading).dy, lessThan(120));
  });

  testWidgets('the real editor announces typed changes', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages/promo');
    await tester.type('Id', 'promo-2');
    await tester.browseTo('$shop/messages');
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tester.tapText('Leave without saving');
    expect(find.byType(MessageEditor), findsNothing);
    expect(server.production.messages.single.id, 'promo');
  });

  testWidgets('Tab goes from the form to its own buttons', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(
      server,
      '$shop/messages/promo',
      size: const Size(1280, 800),
    );
    BuildContext focused() => FocusManager.instance.primaryFocus!.context!;
    bool inEditor() =>
        focused().findAncestorWidgetOfExactType<MessageEditor>() != null;

    await tester.tap(find.byType(TextFormField).first);
    await tester.pump();
    expect(inEditor(), isTrue);
    var last = focused();
    for (var i = 0; i < 200 && inEditor(); i++) {
      last = focused();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    final button = last.findAncestorWidgetOfExactType<FilledButton>();
    expect((button?.child as Text?)?.data, 'Save draft');
  });

  testWidgets('the drawer replaces the rail on a narrow screen', (
    tester,
  ) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages', size: const Size(360, 800));
    expect(find.byType(NavigationRail), findsNothing);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tapText('Publish');
    expect(find.text('Publish 1 change to Production'), findsOneWidget);
  });
}
