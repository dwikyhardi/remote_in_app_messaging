import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_app/editor/message_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'helpers.dart';

void main() {
  testWidgets('shows old and new values, then publishes', (tester) async {
    final server = FakeServer.withShop();
    final env = server.production
      ..add(message('promo'))
      ..add(message('old'))
      ..publish();
    env.messages.removeLast();
    env
      ..find('promo').json = message('promo', title: 'Better title')
      ..add(message('fresh'));
    await tester.open(server, '$shop/publish');

    expect(find.text('Variant 1: title'), findsOneWidget);
    expect(find.text('Before: Title of promo'), findsOneWidget);
    expect(find.text('After: Better title'), findsOneWidget);
    expect(find.text('fresh ("Title of fresh")'), findsOneWidget);
    expect(find.text('old ("Title of old")'), findsOneWidget);

    await tester.type('Note (optional)', 'Winter sale');
    await tester.tapText('Publish 3 changes to Production');
    expect(find.text('Version 2 is live'), findsOneWidget);
    expect(
      find.text('https://iam.example.com/v1/shop/production/messages.json'),
      findsOneWidget,
    );
    expect(find.text('Send to Firebase Remote Config'), findsNothing);
    expect(env.versions.last.note, 'Winter sale');
    await tester.tapText('Close');
    expect(
      find.text('Everything is published. App users get version 2.'),
      findsOneWidget,
    );
  });

  testWidgets('errors block publishing and link to the message', (
    tester,
  ) async {
    final server = FakeServer.withShop()
      ..production.add(message('promo', extra: {'layout': 'hologram'}));
    await tester.open(server, '$shop/publish');
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Publish 1 change to Production'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
    await tester.tapText('Open promo');
    expect(find.byType(MessageEditor), findsOneWidget);
  });

  testWidgets('stale shows the new comparison and publishes nothing', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    final env = server.production..add(message('mine'));
    await tester.open(server, '$shop/publish');
    await tester.type('Note (optional)', 'Mine');
    server.beforeNextChange = () => env.add(message('theirs'));
    await tester.tapText('Publish 1 change to Production');
    expect(env.versions, isEmpty);
    expect(find.textContaining('Nothing was published'), findsOneWidget);
    expect(find.text('theirs ("Title of theirs")'), findsOneWidget);
    expect(find.text('Mine'), findsOneWidget, reason: 'the note stays');

    await tester.tapText('Publish 2 changes to Production');
    expect(env.versions.single.messageCount, 2);
  });

  testWidgets('stale, and nothing is left to publish', (tester) async {
    final server = FakeServer.withShop();
    final env = server.production..add(message('mine'));
    await tester.open(server, '$shop/publish');
    server.beforeNextChange = env.publish;
    await tester.tapText('Publish 1 change to Production');
    expect(env.versions, hasLength(1));
    expect(find.textContaining('Everything is published'), findsOneWidget);
    expect(find.textContaining('nothing left to publish'), findsOneWidget);
    expect(find.textContaining('publish again'), findsNothing);
  });

  testWidgets('the order is shown when an added message goes first', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    final env = server.production
      ..add(message('a'))
      ..add(message('b'))
      ..publish()
      ..add(message('fresh'));
    await tester.open(server, '$shop/publish');
    expect(find.text('fresh ("Title of fresh")'), findsOneWidget);
    expect(find.text('New order'), findsNothing, reason: 'added at the end');

    env.messages.insert(0, env.messages.removeLast());
    await tester.open(server, '$shop/publish');
    expect(find.text('New order'), findsOneWidget);
    expect(find.text('1. fresh'), findsOneWidget);
    expect(find.text('3. b'), findsOneWidget);
    expect(find.text('Publish 1 change to Production'), findsOneWidget);
  });

  testWidgets('a value of another type never looks the same', (tester) async {
    Json event(Json details) => message(
      'promo',
      extra: {
        'trigger': {
          'type': 'on_event',
          'eventName': 'paid',
          'eventParamsMatch': details,
        },
      },
    );
    final server = FakeServer.withShop();
    final env = server.production
      ..add(event({'a': 1, 'b': true, 'c': null, 'd': 'x', 'e': null, 'f': 1}))
      ..publish();
    env.find('promo').json = event({
      'a': '1',
      'b': 'yes',
      'c': 'empty',
      'd': 'y',
      'e': 'z',
      'f': 'one',
      'g': '2',
    });
    await tester.open(server, '$shop/publish');
    for (final text in [
      'Before: 1',
      'After: "1"',
      'Before: true',
      'After: "yes"',
      'Before: null',
      'After: "empty"',
      'Before: x',
      'After: y',
      'Before: empty',
      'After: z',
      'After: "one"',
      'Added: "2"',
    ]) {
      expect(find.text(text), findsAtLeast(1), reason: text);
    }
  });

  group('a double tap sends once:', () {
    testWidgets('publish', (tester) async {
      final server = FakeServer.withShop()..production.add(message('promo'));
      await tester.open(server, '$shop/publish');
      await tester.doubleTapText('Publish 1 change to Production');
      expect(find.text('Version 1 is live'), findsOneWidget);
      expect(find.textContaining('Nothing was published'), findsNothing);
      expect(server.log.where((line) => line.endsWith('/publish')), [
        'POST /api/apps/shop/envs/production/publish',
      ]);
    });

    testWidgets('import', (tester) async {
      final server = FakeServer.withShop();
      await tester.open(server, '$shop/settings');
      await tester.type('Or paste the JSON', jsonEncode([message('a')]));
      await tester.doubleTapText('Import into the drafts');
      expect(find.textContaining('Nothing was imported'), findsNothing);
      expect(
        server.log.where((line) => line.endsWith('/import')),
        hasLength(1),
      );
    });

    testWidgets('send to Firebase', (tester) async {
      final server = FakeServer.withShop();
      server.production
        ..keys = {'main': 'demo-project'}
        ..remoteSettings = {'key': 'main', 'parameter': 'in_app_messages'}
        ..add(message('promo'));
      await tester.open(server, '$shop/publish');
      await tester.tapText('Publish 1 change to Production');
      await tester.doubleTapText('Send to Firebase Remote Config');
      await tester.doubleTapText('Send to Firebase');
      expect(find.textContaining('Sent. Apps get it'), findsOneWidget);
      expect(server.log.where((line) => line.endsWith('/push')), hasLength(1));
      await tester.tapText('Close');
      expect(find.textContaining('Everything is published'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('drop changes, through one question', (tester) async {
      final server = FakeServer.withShop();
      server.production
        ..add(message('promo'))
        ..publish()
        ..add(message('mistake'));
      await tester.open(server, '$shop/publish');
      await tester.doubleTapText('Drop all unpublished changes');
      await tester.doubleTapText('Drop changes');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Everything is published'), findsOneWidget);
      expect(
        server.log.where((line) => line.endsWith('/discard')),
        hasLength(1),
      );
    });

    testWidgets('copy into drafts', (tester) async {
      final server = FakeServer.withShop();
      server.production
        ..add(message('promo'))
        ..publish();
      await tester.open(server, '$shop/history/1');
      await tester.doubleTapText('Copy into drafts');
      expect(
        server.log.where((line) => line.endsWith('/to-draft')),
        hasLength(1),
      );
      expect(find.textContaining('now hold version 1'), findsOneWidget);
    });
  });

  testWidgets('unpublished changes can be dropped', (tester) async {
    final server = FakeServer.withShop();
    server.production
      ..add(message('promo'))
      ..publish()
      ..add(message('mistake'));
    await tester.open(server, '$shop/publish');
    await tester.tapText('Drop all unpublished changes');
    await tester.tapText('Drop changes');
    expect(server.production.messages.single.id, 'promo');
    expect(find.textContaining('Everything is published'), findsOneWidget);
  });

  group('history', () {
    FakeServer twoVersions() {
      final server = FakeServer.withShop();
      final env = server.production
        ..add(message('promo'))
        ..publish(note: 'First');
      env.find('promo').json = message('promo', title: 'Second title');
      env.publish();
      return server;
    }

    testWidgets('makes an old version live after one yes', (tester) async {
      final server = twoVersions()..production.add(message('draft'));
      await tester.open(server, '$shop/history');
      expect(find.text('Version 2 (live now)'), findsOneWidget);
      expect(find.text('Note: First'), findsOneWidget);
      await tester.tapText('Make this version live again');
      await tester.tapText('Make it live');
      expect(find.text('Version 3 is live'), findsOneWidget);
      await tester.tapText('Close');
      expect(find.text('Version 3 (live now)'), findsOneWidget);
      expect(
        find.textContaining('Same content as version 1'),
        findsOneWidget,
      );
      expect(server.production.messages, hasLength(2), reason: 'drafts stay');
    });

    testWidgets('compares with the live version', (tester) async {
      await tester.open(twoVersions(), '$shop/history/1');
      expect(find.text('Before: Second title'), findsOneWidget);
      expect(find.text('After: Title of promo'), findsOneWidget);
    });

    testWidgets('copying into drafts warns when drafts get lost', (
      tester,
    ) async {
      final server = twoVersions()..production.add(message('draft'));
      await tester.open(server, '$shop/history/1');
      await tester.tapText('Copy into drafts');
      expect(find.text('Replace the drafts?'), findsOneWidget);
      await tester.tapText('Cancel');
      expect(server.production.messages, hasLength(2));
      await tester.tapText('Copy into drafts');
      await tester.tapText('Replace the drafts');
      expect(server.production.messages.single.json, message('promo'));
      expect(find.text('Unpublished changes'), findsOneWidget);
    });
  });

  group('delivery', () {
    testWidgets('read tokens', (tester) async {
      final server = FakeServer.withShop();
      await tester.open(server, '$shop/delivery');
      expect(find.textContaining('Bearer'), findsNothing);
      await tester.tapText('Make a token');
      await tester.type('Name', 'Android app');
      await tester.tapText('Make token');
      expect(find.text('iam_secret'), findsOneWidget);
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.tap(find.byTooltip('Copy the token'));
      await tester.pumpAndSettle();
      expect(clipboard, 'iam_secret');
      await tester.tapText('Close');
      expect(find.text('iam_secret'), findsNothing);
      expect(find.text('Android app'), findsOneWidget);

      await tester.tapText('Ask for a read token');
      await tester.tapText('Ask for a token');
      expect(server.production.requireToken, isTrue);
      expect(find.textContaining('Bearer YOUR_READ_TOKEN'), findsOneWidget);

      await tester.tap(find.byTooltip('Delete the token Android app'));
      await tester.pumpAndSettle();
      await tester.tapText('Delete');
      expect(server.production.tokens, isEmpty);
    });

    testWidgets('a token that was not copied is not lost by accident', (
      tester,
    ) async {
      final server = FakeServer.withShop();
      await tester.open(server, '$shop/delivery');
      await tester.tapText('Make a token');
      await tester.type('Name', 'Android app');
      await tester.tapText('Make token');

      await tester.browseTo('$shop/messages');
      expect(find.text('Leave without saving?'), findsOneWidget);
      expect(find.textContaining('did not copy the token'), findsOneWidget);
      await tester.tapText('Stay');
      expect(find.text('iam_secret'), findsOneWidget);

      await tester.tapText('Close');
      expect(find.text('Close without copying?'), findsOneWidget);
      await tester.tapText('Go back');
      expect(find.text('iam_secret'), findsOneWidget);

      await tester.tapText('Close');
      await tester.tapText('Close without copying');
      expect(find.text('iam_secret'), findsNothing);
      await tester.browseTo('$shop/messages');
      expect(find.text('Leave without saving?'), findsNothing);
      expect(find.textContaining('There are no messages yet'), findsOneWidget);
    });

    testWidgets('Remote Config stays hidden without a key', (tester) async {
      await tester.open(FakeServer.withShop(), '$shop/delivery');
      expect(find.textContaining('firebase-keys'), findsOneWidget);
      expect(find.text('Parameter name'), findsNothing);
    });

    testWidgets('Remote Config: set up, preview, changed meanwhile, send', (
      tester,
    ) async {
      final server = FakeServer.withShop();
      final env = server.production
        ..keys = {'main': 'demo-project'}
        ..add(message('promo'))
        ..publish()
        ..remoteValue = 'not json';
      await tester.open(server, '$shop/delivery');
      await tester.tapText('Save');
      expect(env.remoteSettings, {
        'key': 'main',
        'parameter': 'in_app_messages',
      });

      await tester.tapText('Send to Firebase Remote Config');
      expect(find.textContaining('beta testers'), findsOneWidget);
      expect(find.textContaining('of 1,000,000 characters'), findsOneWidget);

      // Somebody else changes Remote Config while the preview is open.
      env
        ..remoteEtag = 9
        ..remoteValue = jsonEncode({
          'messages': [message('theirs')],
        });
      await tester.tapText('Send to Firebase');
      expect(find.textContaining('Nothing was sent, because'), findsOneWidget);
      expect(find.text('theirs ("Title of theirs")'), findsOneWidget);
      expect(env.lastPush, isNull);

      await tester.tapText('Send to Firebase');
      expect(env.remoteValue, jsonEncode(env.versions.last.document));
      await tester.tapText('Close');
      expect(find.textContaining('Version 1 was sent'), findsOneWidget);
    });

    testWidgets('Remote Config settings that changed need a new yes', (
      tester,
    ) async {
      final server = FakeServer.withShop();
      final env = server.production
        ..keys = {'main': 'demo-project'}
        ..remoteSettings = {'key': 'main', 'parameter': 'in_app_messages'}
        ..add(message('promo'))
        ..publish();
      await tester.open(server, '$shop/delivery');
      await tester.tapText('Send to Firebase Remote Config');
      expect(
        find.textContaining('the parameter in_app_messages with the key file'),
        findsOneWidget,
      );
      env.remoteSettings = {'key': 'main', 'parameter': 'theirs'};
      await tester.tapText('Send to Firebase');
      expect(env.lastPush, isNull);
      expect(find.textContaining('Nothing was sent, because'), findsOneWidget);
      expect(
        find.textContaining('the parameter theirs with the key file'),
        findsOneWidget,
      );
      await tester.tapText('Send to Firebase');
      expect(env.lastPush?['number'], 1);
      await tester.tapText('Close');
      expect(
        find.textContaining('Messages go to the parameter theirs'),
        findsOneWidget,
      );
    });

    testWidgets('publishing offers Remote Config once it is set up', (
      tester,
    ) async {
      final server = FakeServer.withShop();
      server.production
        ..keys = {'main': 'demo-project'}
        ..remoteSettings = {'key': 'main', 'parameter': 'in_app_messages'}
        ..add(message('promo'));
      await tester.open(server, '$shop/publish');
      await tester.tapText('Publish 1 change to Production');
      await tester.tapText('Send to Firebase Remote Config');
      await tester.tapText('Send to Firebase');
      expect(server.production.lastPush?['number'], 1);
    });
  });

  group('settings', () {
    testWidgets('import shows the outcome first', (tester) async {
      final server = FakeServer.withShop();
      final env = server.production..add(message('promo'));
      await tester.open(server, '$shop/settings');
      await tester.type('Or paste the JSON', '{"messages": [\n  oops]}');
      expect(find.textContaining('line 2, column 3'), findsOneWidget);

      final file = jsonEncode([message('promo'), message('extra')]);
      await tester.type('Or paste the JSON', file);
      expect(find.text('extra ("Title of extra")'), findsOneWidget);

      await tester.tapText('Add to the drafts');
      await tester.tapText('Import into the drafts');
      expect(
        find.text('messages[0].id: The id "promo" is already used.'),
        findsOneWidget,
      );
      expect(env.messages, hasLength(1));

      await tester.tapText('Replace the drafts');
      await tester.tapText('Import into the drafts');
      expect(find.text('Replace the drafts?'), findsOneWidget);
      expect(
        find.textContaining('1 change in the drafts is not published'),
        findsOneWidget,
      );
      await tester.tapText('Cancel');
      expect(env.messages, hasLength(1));
      await tester.tapText('Import into the drafts');
      await tester.tapText('Replace the drafts');
      expect([for (final m in env.messages) m.id], ['promo', 'extra']);
      expect(env.settings, isNull, reason: 'a bare list stays a bare list');
    });

    testWidgets('import asks nothing when all drafts are published', (
      tester,
    ) async {
      final server = FakeServer.withShop();
      server.production
        ..add(message('promo'))
        ..publish();
      await tester.open(server, '$shop/settings');
      await tester.type('Or paste the JSON', jsonEncode([message('new')]));
      await tester.tapText('Import into the drafts');
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.production.messages.single.id, 'new');
    });

    testWidgets("the server's words about an unusable id are shown", (
      tester,
    ) async {
      final server = FakeServer.withShop();
      await tester.open(server, '$shop/settings');
      await tester.type('Or paste the JSON', jsonEncode([message('..')]));
      await tester.tapText('Import into the drafts');
      expect(
        find.textContaining('The id ".." cannot be used, because'),
        findsAtLeast(1),
      );
      expect(server.production.messages, isEmpty);
    });

    testWidgets('leaving pasted text asks first', (tester) async {
      final server = FakeServer.withShop();
      await tester.open(server, '$shop/settings');
      await tester.type('Or paste the JSON', '[]');
      await tester.browseTo('$shop/messages');
      expect(find.text('Leave without saving?'), findsOneWidget);
      expect(find.textContaining('not imported'), findsOneWidget);
      await tester.tapText('Stay');
      expect(find.text('[]'), findsOneWidget);

      await tester.tapText('Add an environment');
      await tester.type('Environment name', 'Staging');
      await tester.tapText('Add');
      expect(server.apps.single.envs, hasLength(2));
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tester.tapText('Stay');
      expect(find.text('[]'), findsOneWidget);

      await tester.type('Or paste the JSON', '');
      await tester.tapText('Messages');
      expect(find.text('Leave without saving?'), findsNothing);
      expect(find.textContaining('There are no messages yet'), findsOneWidget);
    });

    testWidgets('import after a change by someone else', (tester) async {
      final server = FakeServer.withShop();
      final env = server.production;
      await tester.open(server, '$shop/settings');
      await tester.type(
        'Or paste the JSON',
        jsonEncode([message('mine')]),
      );
      server.beforeNextChange = () => env.add(message('theirs'));
      await tester.tapText('Import into the drafts');
      expect(find.textContaining('Nothing was imported'), findsOneWidget);
      expect(env.messages.single.id, 'theirs');
    });

    testWidgets('rename, add and delete', (tester) async {
      final server = FakeServer.withShop();
      await tester.open(server, '$shop/settings');
      await tester.tapText('Rename app');
      await tester.type('Name', 'Corner shop');
      await tester.tapText('Rename');
      expect(find.text('Corner shop / Production'), findsOneWidget);

      await tester.tapText('Add an environment');
      await tester.type('Environment name', 'Staging');
      await tester.tapText('Add');
      expect(find.text('Corner shop / Staging'), findsOneWidget);

      await tester.tapText('Settings');
      await tester.tapText('Delete environment');
      await tester.type('Type staging to confirm', 'production');
      await tester.tapText('Delete for good');
      expect(server.apps.single.envs, hasLength(2));
      await tester.type('Type staging to confirm', 'staging');
      await tester.tapText('Delete for good');
      expect(server.apps.single.envs.keys, ['production']);
      expect(find.text('Your apps'), findsOneWidget);
    });
  });
}
