import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/editor/message_editor.dart';
import 'package:iam_dashboard_app/editor/raw_json.dart';
import 'package:iam_dashboard_app/preview/phone_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'harness.dart';

void main() {
  testWidgets('unknown fields, null and order survive an edit', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    final message = jsonDecode(
      '{"x":1,"id":"a","endAt":null,"trigger":{"y":[1]},"variants":[{"z":{},'
      '"content":{"title":"Old","x_sub":"s","style":{"q":1,"titleStyle":'
      '{"fontSize":9,"r":2}}}}]}',
    ) as Map<String, dynamic>;
    await editor.open(message);
    await editor.togglePart('Title text');
    const content = 'variants[0].content';
    await editor.enter('$content.title', '');
    await editor.enter('$content.title', 'New');
    await editor.enter('$content.style.titleStyle.fontSize', '');
    await editor.save();
    expect(
      jsonEncode(editor.saved.single),
      '{"x":1,"id":"a","endAt":null,"trigger":{"y":[1]},"variants":[{"z":{},'
      '"content":{"title":"New","x_sub":"s","style":{"q":1,"titleStyle":'
      '{"r":2}}}}]}',
    );
    expect(message['variants'][0]['content']['title'], 'Old');
  });

  testWidgets('a field takes clicks and names only for itself', (tester) async {
    final semantics = tester.ensureSemantics();
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    final field = tester.getSemantics(
      editor.inside('variants[0].weight', find.byType(EditableText)),
    );
    // On the web this box is an input element that takes clicks.
    expect(field.rect.height, lessThan(80));
    expect(field.label, 'Weight');
    semantics.dispose();
  });

  testWidgets('an emptied style disappears', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.togglePart('Title text');
    const size = 'variants[0].content.style.titleStyle.fontSize';
    await editor.enter(size, '20');
    expect(getAt(editor.preview.message, parsePath(size)), 20);
    await editor.enter(size, '');
    await editor.save();
    expect(editor.saved.single, sampleMessage());
  });

  testWidgets('a value of the wrong type is shown and can be replaced', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(
      sampleMessage({
        'enabled': 'yes',
        'layout': 7,
        'startAt': 5,
        'trigger': 'soon',
        'targeting': {
          'roles': ['a', 3],
          'envs': 'all',
        },
        'frequency': {'maxImpressions': 'many'},
        'variants': [
          {'content': 4},
          null,
        ],
      }),
    );
    for (final part in parts) {
      await editor.togglePart(part);
    }
    expect(tester.takeException(), isNull);
    for (final shown in ['"yes"', '7', '5', '"soon"', '"all"', '"many"', '4']) {
      expect(
        find.textContaining('The message has $shown here'),
        findsOneWidget,
        reason: shown,
      );
    }
    expect(editor.inside('targeting.roles', find.text('3 ⚠')), findsOneWidget);
    await editor.press(editor.inside('enabled', find.text('Remove it')));
    await editor.settle();
    await editor.choose('layout', 'Full screen');
    await editor.enter('frequency.maxImpressions', '2');
    await editor.enter('trigger.delayMs', '10');
    await editor.enter('variants[0].content.title', 'Hi');
    await editor.save();
    expect(
      editor.saved.single,
      sampleMessage({
        'layout': 'fullscreen',
        'startAt': 5,
        'trigger': {'delayMs': 10},
        'targeting': {
          'roles': ['a', 3],
          'envs': 'all',
        },
        'frequency': {'maxImpressions': 2},
        'variants': [
          {
            'content': {'title': 'Hi'},
          },
          null,
        ],
      }),
    );
  });

  testWidgets('a half-typed number keeps the last good value', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.enter('trigger.delayMs', '20');
    await editor.enter('trigger.delayMs', '20x');
    expect(find.textContaining('The value stays 20'), findsOneWidget);
    expect(getAt(editor.preview.message, ['trigger', 'delayMs']), 20);
  });

  testWidgets('event details keep their types', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(
      sampleMessage({
        'trigger': {
          'type': 'on_event',
          'eventName': 'e',
          'eventParamsMatch': {
            'deep': {'a': 1},
            'n': 1,
          },
        },
      }),
    );
    const path = 'trigger.eventParamsMatch';
    expect(
      editor.inside(path, find.textContaining('"deep" is {"a":1}')),
      findsOne,
    );
    final kinds = editor.inside(
      path,
      find.byWidgetPredicate((w) => w is DropdownButton),
    );
    Map<String, dynamic> params() =>
        getAt(editor.preview.message, parsePath(path))! as Map<String, dynamic>;

    for (final (label, value) in [
      ('Text', '1'),
      ('True or false', true),
      ('Empty', null),
      ('Number', 0),
    ]) {
      await editor.press(kinds.first);
      await editor.settle();
      await tester.tap(find.text(label).last);
      await editor.settle();
      expect(params(), {
        'deep': {'a': 1},
        'n': value,
      });
    }
    await editor.press(editor.inside(path, find.text('Add a detail')));
    await tester.pump();
    expect(find.textContaining('Give this detail a name'), findsOneWidget);
    final fields = editor.inside(path, find.byType(EditableText));
    await tester.enterText(fields.at(2), 'n');
    await tester.pump();
    expect(find.textContaining('already used above'), findsOneWidget);
    expect(params()['n'], 0);
    await tester.enterText(fields.at(2), 'm');
    await tester.pump();
    expect(params().keys, ['deep', 'n', 'm']);
  });

  testWidgets('text that is typed but not added still counts', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.enter('targeting.roles', 'admin');
    await editor.save();
    expect(editor.saved.single['targeting'], {
      'roles': ['admin'],
    });
  });

  testWidgets('the color picker writes hex', (tester) async {
    final editor = EditorHarness(tester);
    const path = 'variants[0].content.backgroundColor';
    await editor.open(sampleMessage());
    await editor.press(editor.inside(path, find.byType(IconButton)));
    await editor.settle();
    await editor.press(find.byTooltip('#D32F2F'));
    await tester.pump();
    await editor.press(find.text('Use this color'));
    await editor.settle();
    expect(getAt(editor.preview.message, parsePath(path)), '#D32F2F');
    await editor.enter(path, '#80D32F2F');
    await editor.press(editor.inside(path, find.byType(IconButton)));
    await editor.settle();
    await editor.press(find.byTooltip('#000000'));
    await tester.pump();
    await editor.press(find.text('Use this color'));
    await editor.settle();
    expect(getAt(editor.preview.message, parsePath(path)), '#80000000');
  });

  // ---- Problems ----------------------------------------------------------

  testWidgets('a problem leads to its field', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(
      sampleMessage({
        'variants': [
          {
            'content': {'title': 'One'},
          },
          {
            'content': {
              'title': 'Two',
              'style': {'imageHeight': 'tall'},
            },
          },
        ],
      }),
      size: const Size(1400, 800),
    );
    expect(find.textContaining('would skip this message'), findsWidgets);
    await tester.tap(
      find.textContaining('Variant 2, look: image height. '),
    );
    await editor.stopScrolling();
    await tester.pump();
    final field = editor.at('variants[1].content.style.imageHeight');
    expect(
      find
          .descendant(of: field, matching: find.byType(EditableText))
          .hitTestable(),
      findsOneWidget,
    );
    expect(
      find.descendant(of: field, matching: find.textContaining('number')),
      findsWidgets,
    );
    expect(
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<EditableText>(),
      isNotNull,
    );
  });

  testWidgets('needs an id of its own to save', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage(), takenIds: {'b'});
    for (final id in ['', 'b']) {
      await editor.enter('id', id);
      await editor.save();
      expect(editor.saved, isEmpty);
      expect(find.textContaining('needs an id of its own'), findsOneWidget);
    }
    await editor.enter('id', 'c');
    await editor.save();
    expect(editor.saved.single['id'], 'c');
  });

  testWidgets('an id of dots cannot be opened on the web', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    for (final id in ['.', '..']) {
      await editor.enter('id', id);
      expect(
        editor.inside('id', find.textContaining('web addresses leave')),
        findsOneWidget,
      );
      await editor.save();
      expect(editor.saved, isEmpty);
      expect(find.textContaining('Not saved. An id cannot be'), findsOneWidget);
    }
    await editor.enter('id', '...');
    await editor.save();
    expect(editor.saved.single['id'], '...');
  });

  testWidgets('warns about an id that phones may remember', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage(), publishedIds: {'old_sale'});
    final warning = editor.inside('id', find.textContaining('used before'));
    expect(warning, findsNothing);
    await editor.enter('id', 'old_sale');
    expect(warning, findsOneWidget);
    expect(find.textContaining('would skip this message'), findsNothing);
    await editor.save();
    expect(editor.saved.single['id'], 'old_sale');
  });

  // ---- Input that is not in the message -----------------------------------

  Map<String, dynamic> onPaid([Map<String, dynamic> params = const {}]) =>
      sampleMessage({
        'trigger': {
          'type': 'on_event',
          'eventName': 'paid',
          'delayMs': 100,
          if (params.isNotEmpty) 'eventParamsMatch': params,
        },
      });

  Future<void> expectFocusIn(EditorHarness editor, String path) async {
    await editor.stopScrolling();
    await editor.tester.pump();
    expect(
      editor.inside(
        path,
        find.byElementPredicate(
          (e) => e == FocusManager.instance.primaryFocus?.context,
        ),
      ),
      findsOneWidget,
      reason: '${FocusManager.instance.primaryFocus}',
    );
  }

  testWidgets('does not save while a number cannot be used', (tester) async {
    final editor = EditorHarness(tester);
    const delay = 'trigger.delayMs';
    await editor.open(onPaid());
    for (final text in ['5 000', 'soon', '1.5', '9' * 30]) {
      await editor.enter(delay, text);
      await editor.save();
      expect(editor.saved, isEmpty, reason: text);
      expect(
        find.textContaining(
          'Not saved. Correct or empty this field first: '
          '"When it shows: wait first (milliseconds)"',
        ),
        findsOneWidget,
      );
      await expectFocusIn(editor, delay);
    }
    await editor.enter(delay, '5000');
    await editor.save();
    expect(getAt(editor.saved.single, parsePath(delay)), 5000);
  });

  testWidgets('input that cannot be used survives changes elsewhere', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    const size = 'variants[0].content.style.titleStyle.fontSize';
    const moved = 'variants[1].content.style.titleStyle.fontSize';
    String textOf(String path) => tester
        .widget<EditableText>(editor.inside(path, find.byType(EditableText)))
        .controller
        .text;

    await editor.open(
      sampleMessage({
        'variants': [
          {'content': <String, dynamic>{}},
          {'content': <String, dynamic>{}},
          {'content': <String, dynamic>{}},
        ],
      }),
    );
    await editor.enter('trigger.delayMs', '5 000');
    await editor.press(find.textContaining('Variant 2 ·'));
    await editor.togglePart('Title text');
    await editor.enter(moved, 'big');
    await editor.togglePart('Title text');
    await editor.press(find.textContaining('Variant 1 ·'));
    expect(textOf('trigger.delayMs'), '5 000');
    expect(find.textContaining('Not a whole number'), findsOneWidget);
    await editor.enter('trigger.delayMs', '');

    await editor.save();
    expect(editor.saved, isEmpty);
    await expectFocusIn(editor, moved);
    expect(textOf(moved), 'big');

    // The text moves with its variant, and goes with it.
    await editor.press(find.textContaining('Variant 1 ·'));
    await editor.press(find.text('Delete variant'));
    await editor.press(find.text('Delete'));
    expect(textOf(size), 'big');
    await editor.press(find.text('Delete variant'));
    await editor.press(find.text('Delete'));
    await editor.save();
    expect(editor.saved.single['variants'], hasLength(1));
  });

  testWidgets('does not save event details that would be left out', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    const path = 'trigger.eventParamsMatch';
    final fields = editor.inside(path, find.byType(EditableText));
    await editor.open(onPaid());

    Future<void> expectRefused() async {
      await editor.save();
      expect(editor.saved, isEmpty);
      expect(
        find.textContaining('when the event has these details"'),
        findsOneWidget,
      );
      await expectFocusIn(editor, path);
    }

    await editor.press(find.text('Add a detail'));
    await tester.enterText(fields.last, 'gold');
    await expectRefused();

    // Rebuilding the form and another trigger keep it too.
    await editor.press(find.text('Add variant'));
    await editor.choose('trigger.type', 'The app starts');
    await expectRefused();
    await editor.choose('trigger.type', 'The app reports an event');

    await tester.enterText(fields.first, 'plan');
    await tester.pump();
    await editor.press(find.text('Add a detail'));
    await tester.enterText(fields.at(2), 'plan');
    await expectRefused();
    await editor.press(find.byTooltip('Remove detail 2'));
    await editor.save();
    expect(getAt(editor.saved.single, parsePath(path)), {'plan': 'gold'});
  });

  testWidgets('does not save a detail whose value or name was cleared', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    const path = 'trigger.eventParamsMatch';
    final fields = editor.inside(path, find.byType(EditableText));
    await editor.open(onPaid({'items': 3}));
    for (final text in ['', '3 or 4']) {
      await tester.enterText(fields.last, text);
      await editor.save();
      expect(editor.saved, isEmpty, reason: text);
      expect(find.textContaining('The value stays 3'), findsOneWidget);
    }
    await tester.enterText(fields.last, '4');
    await tester.enterText(fields.first, '');
    await editor.save();
    expect(editor.saved, isEmpty);
    await tester.enterText(fields.first, 'items');
    await editor.save();
    expect(getAt(editor.saved.single, parsePath(path)), {'items': 4});
  });

  testWidgets('leaving asks about input that is not in the message', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(onPaid());
    await editor.enter('trigger.delayMs', '100x');
    await editor.press(find.text('Cancel'));
    expect(find.text('Leave without saving?'), findsOneWidget);
  });

  testWidgets('a half-typed tag becomes a chip on leaving the field', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    const roles = 'targeting.roles';
    await editor.press(editor.inside(roles, find.byType(EditableText)));
    await editor.enter(roles, 'admin');
    await editor.press(editor.inside('id', find.byType(EditableText)));
    expect(
      editor.inside(roles, find.widgetWithText(InputChip, 'admin')),
      findsOneWidget,
    );
    await expectFocusIn(editor, 'id');
  });

  // ---- Variants and preview ----------------------------------------------

  testWidgets('adds, duplicates and deletes variants, and the phone follows', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    Finder inPhone(String text) => find.descendant(
      of: find.byType(PhonePanel),
      matching: find.text(text),
    );
    expect(find.text('Variant 1 · 100%'), findsOneWidget);
    await editor.press(find.text('Duplicate'));
    await editor.settle();
    await editor.enter('variants[1].content.title', 'Second');
    await editor.settle();
    expect(editor.preview.variant, 1);
    expect(inPhone('Second'), findsOneWidget);
    expect(find.text('Variant 2 · 50%'), findsOneWidget);
    await editor.enter('variants[1].weight', '150');
    expect(find.text('Variant 2 · 75%'), findsOneWidget);
    await editor.press(find.text('Variant 1 · 25%'));
    await editor.settle();
    expect(inPhone('Hello'), findsOneWidget);
    await editor.press(find.text('Add variant'));
    await editor.settle();
    expect(editor.preview.variant, 2);
    await editor.press(find.text('Variant 1 · 20%'));
    await editor.settle();
    await editor.press(find.text('Delete variant'));
    await editor.settle();
    await editor.press(find.text('Delete'));
    await editor.settle();
    expect(inPhone('Second'), findsOneWidget);
    await editor.save();
    final variants = editor.saved.single['variants'] as List;
    expect(variants, hasLength(2));
    expect(getAt(variants, [0, 'content', 'title']), 'Second');
    await editor.settle();
    expect(editor.preview.message, isNull);
  });

  testWidgets('a message without variants gets its first one', (tester) async {
    final editor = EditorHarness(tester);
    for (final variants in [<dynamic>[], 'none', null]) {
      await editor.open({'id': 'a', 'variants': variants});
      await editor.press(find.text('Add variant'));
      await editor.settle();
      await editor.enter('variants[0].content.title', 'Hi');
      await editor.save();
      expect(editor.saved.single['variants'], [
        {
          'content': {'title': 'Hi'},
        },
      ]);
    }
  });

  testWidgets('a bad style value leaves the form alone', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(
      sampleMessage({'layout': 'fullscreen'}),
    );
    await editor.togglePart('Layout and background');
    const style = 'variants[0].content.style';
    await editor.enter('$style.padding.all', '-5');
    await editor.settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(IamBody), findsNothing);
    await editor.enter('$style.padding.all', '5');
    await editor.settle();
    expect(find.byType(IamBody), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // ---- Rules people make themselves ---------------------------------------

  testWidgets('Enter in a list keeps the keyboard in the field', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.enter('targeting.roles', 'one');
    final input = tester.testTextInput..log.clear();
    final action = input.setClientArgs!['inputAction'] as String;
    await input.receiveAction(
      TextInputAction.values.singleWhere((value) => '$value' == action),
    );
    await tester.pump();
    // A browser loses the next keys when the text session ends in between.
    expect(
      [for (final call in input.log) call.method],
      isNot(contains('TextInput.clearClient')),
    );
    input.enterText('two');
    await editor.save();
    expect(editor.saved.single['targeting'], {
      'roles': ['one', 'two'],
    });
  });

  testWidgets('rules can be added, changed and removed', (tester) async {
    final editor = EditorHarness(tester);
    const rule = 'targeting.rules[0]';
    await editor.open(sampleMessage());
    await editor.press(find.text('Add a rule'));
    await editor.enter('$rule.attribute', 'plan');
    await editor.enter('$rule.values', 'gold');
    await editor.press(find.text('Add a rule'));
    await editor.enter('targeting.rules[1].attribute', 'points');
    await editor.choose('targeting.rules[1].op', 'Is at least');
    await editor.enter('targeting.rules[1].values', '100');
    await editor.press(find.text('Add a rule'));
    await editor.choose('targeting.rules[2].op', 'Has no value');
    expect(editor.at('targeting.rules[2].values'), findsNothing);
    await editor.enter('targeting.rules[2].attribute', 'last_order');
    await editor.save();
    expect(editor.saved.single['targeting'], {
      'rules': [
        {
          'attribute': 'plan',
          'op': 'any_of',
          'values': ['gold'],
        },
        {
          'attribute': 'points',
          'op': 'at_least',
          'values': ['100'],
        },
        {'op': 'is_not_set', 'attribute': 'last_order'},
      ],
    });

    await editor.open(editor.saved.single);
    await editor.press(find.text('Remove rule 1'));
    await editor.press(find.text('Remove rule 2'));
    expect(editor.preview.message!['targeting'], {
      'rules': [
        {
          'attribute': 'points',
          'op': 'at_least',
          'values': ['100'],
        },
      ],
    });
    await editor.press(find.text('Remove rule 1'));
    expect(editor.preview.message!.containsKey('targeting'), isFalse);
  });

  testWidgets('another comparison keeps the values until they change', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    const rule = 'targeting.rules[0]';
    List<dynamic>? values() =>
        getAt(editor.preview.message, parsePath('$rule.values')) as List?;
    await editor.open(
      sampleMessage({
        'targeting': {
          'rules': [
            {
              'attribute': 'plan',
              'values': ['gold', 'silver'],
            },
          ],
        },
      }),
    );
    await editor.choose('$rule.op', 'Is at least');
    expect(values(), ['gold', 'silver']);
    expect(
      editor.inside('$rule.values', find.text('gold, silver')),
      findsOneWidget,
    );
    // Typing goes on in the same field, also once it is a number.
    final field = editor.inside('$rule.values', find.byType(EditableText));
    final before = tester.state(field);
    await editor.enter('$rule.values', '1');
    await editor.enter('$rule.values', '12.5');
    expect(tester.state(field), same(before));
    expect(values(), ['12.5']);
    await editor.choose('$rule.op', 'Is one of');
    expect(editor.inside('$rule.values', find.text('12.5')), findsOneWidget);
  });

  testWidgets('a number that cannot be used stays with its rule', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(
      sampleMessage({
        'targeting': {
          'rules': [
            {
              'attribute': 'plan',
              'values': ['gold'],
            },
            {'attribute': 'points', 'op': 'at_least'},
          ],
        },
      }),
    );
    await editor.enter('targeting.rules[1].values', 'many');
    await editor.press(find.text('Remove rule 1'));
    expect(
      editor.inside('targeting.rules[0].values', find.text('many')),
      findsOneWidget,
    );
    await editor.save();
    expect(editor.saved, isEmpty);
    // Nothing is left to correct once the rule asks for something else.
    await editor.choose('targeting.rules[0].op', 'Has any value');
    await editor.save();
    expect(editor.saved.single['targeting'], {
      'rules': [
        {'attribute': 'points', 'op': 'is_set'},
      ],
    });
  });

  // ---- Saving and leaving -------------------------------------------------

  testWidgets('Ctrl+S and Cmd+S save once', (tester) async {
    final editor = EditorHarness(tester);
    for (final key in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      final done = Completer<void>();
      editor.onSave = () => done.future;
      await editor.open(sampleMessage());
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      await tester.tap(find.text('Saving…'), warnIfMissed: false);
      done.complete();
      await editor.settle();
      expect(editor.saved, hasLength(1));
      expect(editor.closed, 1);
      expect(find.text('List of messages'), findsOneWidget);
    }
  });

  testWidgets('a failed save keeps the changes and says why', (tester) async {
    final editor = EditorHarness(tester)
      ..onSave = () async => throw const FormatException('The server is away.');
    await editor.open(sampleMessage());
    await editor.enter('variants[0].content.title', 'Changed');
    await editor.save();
    expect(find.textContaining('The server is away.'), findsOneWidget);
    expect(editor.closed, 0);
    editor.onSave = () async {};
    await editor.save();
    expect(
      getAt(editor.saved.single, parsePath('variants[0].content.title')),
      'Changed',
    );
  });

  testWidgets('leaving asks only when something changed', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.press(find.text('Cancel'));
    await editor.settle();
    expect(editor.closed, 1);

    for (final leave in [
      () => tester.tap(find.text('Cancel')),
      () => tester.binding.handlePopRoute(),
    ]) {
      await editor.open(sampleMessage());
      await editor.enter('variants[0].content.title', 'Changed');
      await leave();
      await editor.settle();
      await editor.press(find.text('Stay'));
      await editor.settle();
      expect(editor.closed, 0);
      expect(find.byType(MessageEditor), findsOneWidget);
      await leave();
      await editor.settle();
      await editor.press(find.text('Leave without saving'));
      await editor.settle();
      expect(editor.closed, 1);
      expect(editor.saved, isEmpty);
      expect(find.text('List of messages'), findsOneWidget);
    }
  });

  testWidgets('JSON is applied only when it is valid', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.press(find.text(parts.last));
    await tester.pump();
    final raw = find.byKey(const ValueKey('raw json'));
    await tester.enterText(raw, '{"id": "a",\n oops}');
    await tester.pump();
    await editor.press(find.text('Apply JSON'));
    await tester.pump();
    expect(find.textContaining('not valid JSON near line 2'), findsOneWidget);
    await editor.save();
    expect(editor.saved, isEmpty);
    expect(find.textContaining('apply or undo'), findsOneWidget);
    await tester.enterText(raw, '[1]');
    await tester.pump();
    await editor.press(find.text('Apply JSON'));
    await tester.pump();
    expect(find.textContaining('starts with {'), findsOneWidget);
    await tester.enterText(
      raw,
      '{"x":1,"id":"a","variants":[{"content":{"title":"Raw"}}]}',
    );
    await tester.pump();
    await editor.press(find.text('Apply JSON'));
    await editor.settle();
    expect(
      tester
          .widget<EditableText>(
            editor.inside(
              'variants[0].content.title',
              find.byType(EditableText),
            ),
          )
          .controller
          .text,
      'Raw',
    );
    await editor.enter('variants[0].content.title', 'Form');
    await editor.save();
    expect(
      jsonEncode(editor.saved.single),
      '{"x":1,"id":"a","variants":[{"content":{"title":"Form"}}]}',
    );
  });

  testWidgets('applying JSON asks before it drops changes in the form', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    const title = 'variants[0].content.title';
    final raw = find.byKey(const ValueKey('raw json'));
    await editor.open(sampleMessage());
    await editor.togglePart(parts.last);

    Future<void> editBoth(Future<void> Function() inForm) async {
      await tester.enterText(
        raw,
        '{"id":"a","variants":[{"content":{"title":"Raw"}}]}',
      );
      await inForm();
      await editor.press(find.text('Apply JSON'));
      expect(find.text('Replace your changes in the form?'), findsOneWidget);
    }

    await editBoth(() => editor.enter(title, 'Form'));
    await editor.press(find.text('Keep my changes'));
    expect(getAt(editor.preview.message, parsePath(title)), 'Form');
    expect(tester.widget<TextField>(raw).controller!.text, contains('Raw'));
    await editor.press(find.text('Apply JSON'));
    await editor.press(find.text('Replace them'));
    expect(getAt(editor.preview.message, parsePath(title)), 'Raw');

    await editBoth(() => editor.enter('trigger.delayMs', '5 000'));
    await editor.press(find.text('Replace them'));
    await editor.save();
    expect(editor.saved, hasLength(1));
  });

  testWidgets('JSON that would change by reading it is refused', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.togglePart(parts.last);
    for (final (text, problem) in [
      ('{"id": "a",\n "id": "b"}', 'The key "id" on line 2 is used twice'),
      ('{"id": "a",\n\n "n": ${'1' * 30}}', 'on line 3 has more digits'),
    ]) {
      await tester.enterText(
        find.byKey(const ValueKey('raw json')),
        text,
      );
      await tester.pump();
      await editor.press(find.text('Apply JSON'));
      expect(find.textContaining(problem), findsOneWidget);
      expect(editor.preview.message!['variants'], isNotNull);
    }
    await editor.save();
    expect(editor.saved, isEmpty);
    final raw = tester.getRect(find.byKey(const ValueKey('raw json')));
    expect(raw.top, inInclusiveRange(0, 900));
  });

  // ---- Small screens and accessibility -----------------------------------

  for (final (size, scale) in [
    (const Size(360, 640), 2.0),
    (const Size(360, 640), 1.0),
    (const Size(1280, 720), 2.0),
  ]) {
    testWidgets('fits ${size.width.toInt()} px at text scale $scale', (
      tester,
    ) async {
      final editor = EditorHarness(tester);
      final sample = jsonDecode(
        File('../samples/valid/every-field.json').readAsStringSync(),
      ) as Map;
      for (final message in [
        getAt(sample, ['messages', 0])! as Map<String, dynamic>,
        sampleMessage({'layout': 'image_only_modal', 'enabled': 3, 'id': ''}),
      ]) {
        await editor.open(message, size: size, textScale: scale);
        for (final part in parts) {
          await editor.togglePart(part);
          expect(tester.takeException(), isNull, reason: part);
        }
        expect(find.text('Save draft').hitTestable(), findsOneWidget);
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
      }
    });
  }

  testWidgets('fields and icon buttons have names', (tester) async {
    final editor = EditorHarness(tester);
    final semantics = tester.ensureSemantics();
    await editor.open(sampleMessage());
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('Tab reaches the buttons after the form', (tester) async {
    final editor = EditorHarness(tester);
    await editor.open(sampleMessage());
    await editor.press(editor.inside('id', find.byType(EditableText)));
    for (var i = 0; i < 200; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      final button = focused.findAncestorWidgetOfExactType<FilledButton>();
      if (button?.child case Text(data: 'Save draft')) return;
    }
    fail('Save was never reached.');
  });
}
