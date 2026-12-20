import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/editor/raw_json.dart';
import 'package:iam_dashboard_app/editor/words.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import '../parity/parity.dart';
import 'harness.dart';

/// The paths of all fields that hold a value.
Iterable<String> _leaves(FieldType type, [String path = '']) sync* {
  switch (type) {
    case ObjectType(:final fields):
      for (final MapEntry(:key, :value) in fields.entries) {
        yield* _leaves(value, path.isEmpty ? key : '$path.$key');
      }
    case ObjectListType(:final item):
      yield* _leaves(item, '$path[0]');
    case _:
      yield path;
  }
}

/// Sets the field at [path] by hand and returns what should be saved.
Future<Object?> _fill(EditorHarness editor, String path) async {
  final tester = editor.tester;
  final (type, words) = fieldAt(parsePath(path))!;
  switch (type) {
    case BoolType():
      final toggle = editor.inside(path, find.byType(Switch));
      toggle.evaluate().isEmpty
          ? await editor.choose(path, 'No')
          : await editor.press(toggle);
      return false;
    case ChoiceType(:final values):
      final value = switch (path) {
        'trigger.type' => 'on_route',
        // The last comparison has no use for values.
        'targeting.rules[0].op' => 'none_of',
        _ => values.last,
      };
      // "Image only" hides nothing, but another layout uses more fields.
      final choice = path == 'layout' ? 'bottom_sheet' : value;
      await editor.choose(path, words.choice(choice));
      return choice;
    case NumberType():
      await editor.enter(path, '7.5');
      return 7.5;
    case WholeNumberType():
      await editor.enter(path, '3');
      return 3;
    case ColorType():
      await editor.enter(path, '#80112233');
      return '#80112233';
    case TextListType():
      await editor.enter(path, 'one');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await editor.enter(path, 'two');
      return ['one', 'two'];
    case DateType():
      await editor.press(editor.inside(path, find.text('Choose')));
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('OK'));
        await editor.settle();
      }
      return endsWith('Z');
    case FreeObjectType():
      await editor.press(editor.inside(path, find.text('Add a detail')));
      final fields = editor.inside(path, find.byType(EditableText));
      await tester.enterText(fields.first, 'plan');
      await tester.enterText(fields.last, 'gold');
      await tester.pump();
      return {'plan': 'gold'};
    case TextType():
      await editor.enter(path, 'text of $path');
      return 'text of $path';
    case ObjectType() || ObjectListType():
      throw ArgumentError(path);
  }
}

void main() {
  test('the form has words for exactly the fields of the package', () {
    Map<String, dynamic> keys(Object entity) =>
        jsonDecode(jsonEncode(entity)) as Map<String, dynamic>;

    void same(String path, Object entity) {
      final (type, words) = fieldAt(parsePath(path))!;
      final known = switch (type) {
        ObjectListType(:final item) => item.fields.keys,
        _ => (type as ObjectType).fields.keys,
      };
      expect(words.fields.keys.toSet(), keys(entity).keys.toSet());
      expect(words.fields.keys.toSet(), known.toSet());
    }

    const content = 'variants[0].content';
    same('', const InAppMessage(id: 'a'));
    same('trigger', const IamTrigger());
    same('targeting', const IamTargeting());
    same('targeting.rules', const IamTargetingRule());
    same('frequency', const IamFrequency());
    same('variants', const IamVariant());
    same(content, const IamContent());
    same('$content.primaryCta', const IamCta());
    same('$content.secondaryCta', const IamCta());
    same('$content.style', const IamBodyStyle());
    for (final button in [
      '$content.primaryCta.style',
      '$content.secondaryCta.style',
      '$content.style.primaryCtaStyle',
      '$content.style.secondaryCtaStyle',
    ]) {
      same(button, const IamCtaButtonStyle());
      same('$button.textStyle', const IamTextStyle());
      same('$button.padding', const IamEdgeInsets());
      same('$button.minimumSize', const IamSize());
      same('$button.borderRadius', const IamBorderRadius());
      same('$button.border', const IamBorderSide());
    }
    same('$content.style.padding', const IamEdgeInsets());
    same('$content.style.titleStyle', const IamTextStyle());
    same('$content.style.bodyStyle', const IamTextStyle());
    same('$content.style.imageBorderRadius', const IamBorderRadius());
    same('$content.style.closeButtonAlignment', const IamAlignment());
    same('$content.style.ctaMinimumSize', const IamSize());
    same('$content.style.ctaBorderRadius', const IamBorderRadius());
  });

  testWidgets('every field can be set, and the package reads it', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    await editor.open({
      'id': 'a',
      'targeting': {
        'rules': [<String, dynamic>{}],
      },
      'variants': [
        {
          'content': {
            'primaryCta': <String, dynamic>{},
            'secondaryCta': <String, dynamic>{},
          },
        },
      ],
    });
    final expected = <String, Object?>{};

    Future<void> fillWhatIsOpen() async {
      for (final path in _leaves(messageFields)) {
        if (expected.containsKey(path)) continue;
        if (editor.at(path).evaluate().isEmpty) continue;
        expected[path] = await _fill(editor, path);
        if (path == 'trigger.routePath') {
          // The other fields of a trigger need another kind of trigger.
          final words = fieldAt(['trigger', 'type'])!.$2;
          await editor.choose('trigger.type', words.choice('on_event'));
          expected['trigger.type'] = 'on_event';
        }
      }
    }

    await fillWhatIsOpen();
    for (final part in parts) {
      await editor.togglePart(part);
      await fillWhatIsOpen();
      await editor.togglePart(part);
    }
    expect(expected.keys.toSet(), _leaves(messageFields).toSet());
    expect(tester.takeException(), isNull);

    await editor.save();
    final message = editor.saved.single;
    for (final MapEntry(key: path, :value) in expected.entries) {
      expect(getAt(message, parsePath(path)), value, reason: path);
    }
    expectPackageReads(jsonEncode([message]));

    // A field the package has and the form does not would be null here.
    void expectFilled(Object? value, String path) {
      expect(value, isNotNull, reason: path);
      if (value is Map) {
        value.forEach((key, child) => expectFilled(child, '$path.$key'));
      } else if (value is List) {
        expect(value, isNotEmpty, reason: path);
        for (final child in value) {
          expectFilled(child, path);
        }
      }
    }

    final read = const InAppMessagesParser().parseMap([message]).single;
    expectFilled(jsonDecode(jsonEncode(read)), 'message');
  });

  testWidgets('every layout and trigger is read by the package', (
    tester,
  ) async {
    final editor = EditorHarness(tester);
    for (final path in ['layout', 'trigger.type']) {
      final (type, words) = fieldAt(parsePath(path))!;
      for (final value in (type as ChoiceType).values) {
        await editor.open(sampleMessage());
        await editor.choose(path, words.choice(value));
        await editor.save();
        expect(getAt(editor.saved.single, parsePath(path)), value);
        expectPackageReads(jsonEncode({'messages': editor.saved}));
      }
    }
  });
}
