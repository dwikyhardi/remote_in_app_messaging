import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_app/editor/message_editor.dart';
import 'package:iam_dashboard_app/messages.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'helpers.dart';

/// Fields no version of the dashboard knows, at every level.
final Json _strange = message(
  'promo',
  extra: {
    'team': {
      'owner': 'growth',
      'tags': [1, null, 'x'],
    },
    'futureFlag': null,
    'variants': [
      {
        'weight': 1.5,
        'experiment': 'b',
        'content': {
          'title': 'Hi',
          'lottie': {'file': 'a.json', 'loop': false},
          'primaryCta': {'label': 'OK', 'action': 'close', 'haptic': 'light'},
        },
      },
    ],
  },
);

/// What the row of [id] says, top to bottom.
Finder _inRow(WidgetTester tester, String id, String text) => find.descendant(
  of: find.ancestor(of: find.text(id), matching: find.byType(Card)),
  matching: find.text(text),
);

void main() {
  testWidgets('status comes from the published copy, changes are marked', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    final env = server.production
      ..add(message('live'))
      ..add(message('later', extra: {'startAt': '2999-01-01T00:00:00Z'}))
      ..add(message('over', extra: {'endAt': '2001-01-01T00:00:00Z'}))
      ..add(message('off', extra: {'enabled': false}))
      ..add(message('gone'))
      ..publish();
    env.messages.removeLast();
    env
      ..find('live').json = message('live', extra: {'enabled': false})
      ..add(message('fresh'))
      ..add(message('broken', extra: {'layout': 'hologram'}));
    await tester.open(server, '$shop/messages');

    expect(_inRow(tester, 'live', 'Live'), findsOneWidget);
    expect(_inRow(tester, 'live', 'Unpublished changes'), findsOneWidget);
    expect(_inRow(tester, 'live', 'Turned off in the drafts'), findsOneWidget);
    expect(_inRow(tester, 'later', 'Scheduled'), findsOneWidget);
    expect(_inRow(tester, 'over', 'Ended'), findsOneWidget);
    expect(_inRow(tester, 'over', 'Unpublished changes'), findsNothing);
    expect(_inRow(tester, 'off', 'Off'), findsOneWidget);
    expect(_inRow(tester, 'fresh', 'Draft'), findsOneWidget);
    expect(
      _inRow(tester, 'broken', '1 problem to fix before publishing'),
      findsOneWidget,
    );
    expect(
      _inRow(tester, 'gone', 'Deleted, still live until you publish'),
      findsOneWidget,
    );
    expect(
      find.textContaining('4 changes in the drafts are not published yet'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('4'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('duplicate and turn off change nothing else', (tester) async {
    final server = FakeServer.withShop()
      ..production.add(_strange)
      ..production.publish();
    final before = server.production.versions.single.document;
    await tester.open(server, '$shop/messages');

    await tester.pick('promo', 'Duplicate');
    expect(server.production.messages, hasLength(2));
    expect(
      server.production.find('promo-copy').json,
      {..._strange, 'id': 'promo-copy'},
    );

    await tester.pick('promo', 'Turn off');
    expect(server.production.find('promo').json, {
      ..._strange,
      'enabled': false,
    });
    await tester.pick('promo', 'Turn on');
    expect(server.production.find('promo').json, _strange);
    expect(server.production.versions.single.document, same(before));
  });

  testWidgets('a copy never takes the id of a published message', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    server.production
      ..add(message('promo'))
      ..add(message('promo-copy'))
      ..publish()
      ..messages.removeLast();
    await tester.open(server, '$shop/messages');
    await tester.pick('promo', 'Duplicate');
    expect(server.production.messages.last.id, 'promo-copy-2');
  });

  testWidgets('the editor knows published ids that are gone from the drafts', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    server.production
      ..add(message('promo'))
      ..add(message('old'))
      ..publish()
      ..messages.removeLast()
      ..add(message('fresh'));
    await tester.open(server, '$shop/messages/promo');
    MessageEditor editor() => tester.widget(find.byType(MessageEditor));
    expect(editor().publishedIds, {'old'});
    expect(editor().takenIds, {'fresh'});
    await tester.open(server, '$shop/messages/new?layout=modal');
    expect(editor().publishedIds, {'old'});
  });

  testWidgets('delete asks first and says what app users see', (tester) async {
    final server = FakeServer.withShop()
      ..production.add(message('promo'))
      ..production.publish();
    await tester.open(server, '$shop/messages');
    await tester.pick('promo', 'Delete');
    expect(
      find.textContaining('App users keep getting it until you publish'),
      findsOneWidget,
    );
    await tester.tapText('Cancel');
    expect(server.production.messages, hasLength(1));
    await tester.pick('promo', 'Delete');
    await tester.tapText('Delete');
    expect(server.production.messages, isEmpty);
    expect(
      find.text('Deleted, still live until you publish'),
      findsOneWidget,
    );
  });

  testWidgets('delete of a message that was live once', (tester) async {
    final server = FakeServer.withShop();
    server.production
      ..add(message('promo'))
      ..publish()
      ..messages.clear()
      ..publish()
      ..add(message('promo'));
    await tester.open(server, '$shop/messages');
    await tester.pick('promo', 'Delete');
    expect(find.textContaining('It is not published now.'), findsOneWidget);
    expect(find.textContaining('never published'), findsNothing);
  });

  testWidgets('fields left out read as their default', (tester) async {
    final plain = message('plain')
      ..remove('layout')
      ..remove('trigger')
      ..remove('enabled');
    final server = FakeServer.withShop();
    server.production
      ..add(plain)
      ..add(message('odd', extra: {'layout': 3, 'trigger': 'x'}));
    await tester.open(server, '$shop/messages');
    expect(
      _inRow(tester, 'plain', 'Box in the middle (modal) · The app starts'),
      findsOneWidget,
    );
    expect(_inRow(tester, 'odd', '3 · No trigger'), findsOneWidget);

    await tester.tapText('Layout');
    await tester.tapText('Box in the middle (modal)');
    await tester.tapText('Shows when');
    await tester.tapText('The app starts');
    expect(find.text('plain'), findsOneWidget);
    expect(find.text('odd'), findsNothing);
  });

  testWidgets('a stored id no address can hold says what to do', (
    tester,
  ) async {
    final server = FakeServer.withShop()..production.add(message('..'));
    await tester.open(server, '$shop/messages');
    await tester.pick('..', 'Turn off');
    expect(find.textContaining('import the file'), findsOneWidget);
    await tester.pick('..', 'Delete');
    await tester.tapText('Delete');
    expect(find.textContaining('import the file'), findsOneWidget);
    expect(server.production.messages.single.json, message('..'));
    expect(server.log.where((line) => !line.startsWith('GET')), isEmpty);
  });

  testWidgets('the pointer lights up the whole row', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages');
    final card = find.ancestor(
      of: find.text('promo'),
      matching: find.byType(Card),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.text('promo')));
    await tester.pumpAndSettle();
    final ink = Material.of(tester.element(find.text('promo'))) as RenderBox;
    expect(ink.size, tester.getSize(card));
    expect(ink, paints..rect(rect: Offset.zero & ink.size));
  });

  testWidgets('filters on a phone are an even grid', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages', size: const Size(360, 800));
    final boxes = [
      for (final label in ['Search', 'Status', 'Layout', 'Shows when'])
        tester.getRect(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(InputDecorator),
          ),
        ),
    ];
    expect({for (final box in boxes) box.width}, {(360 - 2 * 16 - 12) / 2});
    expect({for (final box in boxes) box.top}, hasLength(2));
    expect({for (final box in boxes) box.left}, {16, 186});

    await tester.tapText('Layout');
    await tester.tapText('Image only');
    expect(find.text('No message fits this search.'), findsOneWidget);
  });

  testWidgets('order can change, but not while rows are hidden', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    server.production
      ..add(message('a'))
      ..add(message('b', title: 'Summer'))
      ..add(message('c', extra: {'layout': 'fullscreen'}));
    await tester.open(server, '$shop/messages');
    List<String> order() => [for (final m in server.production.messages) m.id];
    IconButton button(String tooltip) => tester.widget(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );

    expect(button('Move a up').onPressed, isNull);
    expect(button('Move c down').onPressed, isNull);
    await tester.tap(find.byTooltip('Move c up'));
    await tester.pumpAndSettle();
    expect(order(), ['a', 'c', 'b']);
    await tester.tap(find.byTooltip('Move a down'));
    await tester.pumpAndSettle();
    expect(order(), ['c', 'a', 'b']);

    await tester.type('Search id, title and text', 'SUMMER');
    expect(find.text('b'), findsOneWidget);
    expect(find.text('a'), findsNothing);
    expect(button('Move b up').onPressed, isNull);

    await tester.type('Search id, title and text', 'nothing like this');
    await tester.tapText('Show all messages');
    expect(find.text('a'), findsOneWidget);
    await tester.tapText('Layout');
    await tester.tapText('Full screen');
    expect(find.text('c'), findsOneWidget);
    expect(find.text('a'), findsNothing);
  });

  testWidgets('a change by someone else is shown, not overwritten', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    final env = server.production
      ..add(message('a'))
      ..add(message('b'));
    await tester.open(server, '$shop/messages');
    server.beforeNextChange = () => env.add(message('theirs'));
    await tester.tap(find.byTooltip('Move b up'));
    await tester.pumpAndSettle();
    expect([for (final m in env.messages) m.id], ['a', 'b', 'theirs']);
    expect(find.text('Somebody changed this.'), findsOneWidget);
    expect(find.text('theirs'), findsOneWidget);
  });

  testWidgets('a new message starts from a layout', (tester) async {
    final server = FakeServer.withShop()..production.add(message('promo'));
    await tester.open(server, '$shop/messages');
    await tester.tapText('New message');
    await tester.tapText(layoutNames['bottom_sheet']!);
    final editor = tester.widget<MessageEditor>(find.byType(MessageEditor));
    expect(editor.initial['layout'], 'bottom_sheet');
    expect(editor.takenIds, {'promo'});
    expect(editor.publishedIds, isEmpty);
    await editor.onSave(editor.initial);
    editor.onClose();
    await tester.pumpAndSettle();
    expect(server.production.messages.last.id, 'new-message');
    expect(find.text('new-message'), findsOneWidget);
  });

  testWidgets('saving over a newer version needs a second save', (
    tester,
  ) async {
    final server = FakeServer.withShop();
    final env = server.production..add(message('promo'));
    await tester.open(server, '$shop/messages/promo');
    final editor = tester.widget<MessageEditor>(find.byType(MessageEditor));
    expect(editor.initial, message('promo'));
    expect(editor.takenIds, isEmpty);

    final theirs = message('promo', title: 'Theirs');
    final mine = message('promo', title: 'Mine');
    env.find('promo')
      ..json = theirs
      ..rev = ++env.draftRev;
    await expectLater(
      editor.onSave(mine),
      throwsA(
        isA<ApiException>().having((e) => '$e', 'text', contains('Save again')),
      ),
    );
    expect(env.messages.single.json, theirs);
    await editor.onSave(mine);
    expect(env.messages.single.json, mine);

    env.messages.clear();
    await expectLater(
      editor.onSave(mine),
      throwsA(
        isA<ApiException>().having((e) => '$e', 'text', contains('deleted')),
      ),
    );
    await editor.onSave(mine);
    expect(env.messages.single.json, mine);
  });

  testWidgets('a message called "new" can be opened', (tester) async {
    final server = FakeServer.withShop()..production.add(message('new'));
    await tester.open(server, '$shop/messages');
    await tester.tapText('Title of new');
    expect(
      tester.widget<MessageEditor>(find.byType(MessageEditor)).initial['id'],
      'new',
    );
  });

  test('warnings are not errors', () {
    final issues = checkMessage(newMessage('image_only_modal', 'x'));
    expect(issues, isNotEmpty);
    expect(issues.every((i) => i.level == IssueLevel.warning), isTrue);
  });
}
