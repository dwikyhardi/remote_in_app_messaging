import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'parity.dart';

/// Errors about an address apps refuse: the package still reads the message,
/// and leaves the address out instead.
const _refusedAddress = {'url_not_web', 'unsafe_address'};

bool hasError(Object? message) => checkMessage(message).any(
  (issue) =>
      issue.level == IssueLevel.error && !_refusedAddress.contains(issue.code),
);

/// Fails when the checks and the real parser disagree about [message].
void expectSameVerdict(Object? message, String what) {
  final skipped = packageSkips(message);
  expect(
    hasError(message),
    skipped,
    reason:
        '$what: the package ${skipped ? 'skips' : 'reads'} this message, the '
        'checks say ${[for (final i in checkMessage(message)) i.toJson()]}',
  );
}

List<File> samples(String folder) => [
  for (final file in Directory('../samples/$folder').listSync())
    if (file.path.endsWith('.json')) file as File,
];

List<Object?> messagesOf(Object? document) =>
    (document is Map ? document['messages'] : document) as List;

/// A value the package accepts for [type], with every field of objects set.
Object? fullValue(FieldType type) => switch (type) {
  TextType() => 'text',
  ColorType() => '#112233',
  DateType() => '2026-01-31T09:00:00.000Z',
  BoolType() => false,
  NumberType() => 1.5,
  WholeNumberType() => 7,
  ChoiceType(:final values) => values.last,
  TextListType() => ['one', 'two'],
  FreeObjectType() => {'text': 'a', 'number': 1.5, 'flag': true, 'none': null},
  ObjectType(:final fields) => {
    for (final MapEntry(:key, :value) in fields.entries) key: fullValue(value),
  },
  ObjectListType(:final item) => [fullValue(item), fullValue(item)],
};

/// Every place in [value] that can hold something else, as a list of keys and
/// indexes.
Iterable<List<Object>> places(Object? value) sync* {
  final children = switch (value) {
    Map() => value.entries.map((e) => (e.key as Object, e.value)),
    List() => value.indexed.map((e) => (e.$1 as Object, e.$2)),
    _ => const <(Object, Object?)>[],
  };
  for (final (step, child) in children) {
    yield [step];
    for (final rest in places(child)) {
      yield [step, ...rest];
    }
  }
}

/// A copy of [value] with [replacement] at [place].
Object? replaced(Object? value, List<Object> place, Object? replacement) {
  if (place.isEmpty) return replacement;
  final [step, ...rest] = place;
  return switch (value) {
    Map() => <String, dynamic>{
      ...value.cast<String, dynamic>(),
      step as String: replaced(value[step], rest, replacement),
    },
    List() => <dynamic>[
      for (final (i, item) in value.indexed)
        i == step ? replaced(item, rest, replacement) : item,
    ],
    _ => throw StateError('Nothing at $place'),
  };
}

/// Values of every JSON type, with the awkward ones of each.
const wrongValues = <Object?>[
  null,
  '',
  'unknown',
  'modal',
  '2026-01-01',
  '2026-02-30T25:61:00+07:00',
  '2026-1-1',
  '999999-01-01',
  '+275761-01-01',
  '#GGHHII',
  0,
  -1,
  5,
  0.5,
  1e20,
  true,
  false,
  <Object?>[],
  <Object?>[1],
  <Object?>[null],
  <Object?>['one'],
  <Object?>[<String, Object?>{}],
  <String, Object?>{},
  <String, Object?>{'unknown': 1},
  <String, Object?>{'all': 'text', 'label': 5, 'type': 'unknown'},
];

void main() {
  final fullMessage = fullValue(messageFields)! as Map<String, dynamic>;
  final fullPlaces = places(fullMessage).toList();

  group('the checks and the package agree', () {
    for (final file in samples('valid')) {
      test('valid sample ${file.uri.pathSegments.last}', () {
        final text = file.readAsStringSync();
        for (final (i, message) in messagesOf(jsonDecode(text)).indexed) {
          expect(
            packageSkips(message),
            isFalse,
            reason: 'messages[$i] is skipped',
          );
          expectSameVerdict(message, 'messages[$i]');
        }
      });
    }

    for (final file in samples('invalid')) {
      test('invalid sample ${file.uri.pathSegments.last}', () {
        final text = file.readAsStringSync();
        expect(const InAppMessagesParser().parse(text), isEmpty);
        for (final (i, message) in messagesOf(jsonDecode(text)).indexed) {
          final issues = checkMessage(message);
          expect(issues, hasLength(1), reason: 'messages[$i]');
          expect(issues.single.level, IssueLevel.error);
        }
      });
    }

    test('every field with every kind of wrong value', () {
      var skipped = 0;
      for (final place in fullPlaces) {
        for (final value in wrongValues) {
          final message = replaced(fullMessage, place, value);
          expectSameVerdict(message, '$place = ${jsonEncode(value)}');
          if (packageSkips(message)) skipped++;
        }
      }
      // Guards against a comparison that finds nothing to compare.
      expect(fullPlaces.length, greaterThan(300));
      expect(skipped, greaterThan(fullPlaces.length * 5));
    });

    test('every field with numbers too large to store', () {
      // JSON text like 1e999 decodes to infinity, which cannot be encoded.
      for (final place in fullPlaces) {
        for (final value in [double.infinity, double.negativeInfinity]) {
          final message = replaced(fullMessage, place, value);
          final skipped = const InAppMessagesParser().parseMap([
            message,
          ]).isEmpty;
          expect(hasError(message), skipped, reason: '$place = $value');
        }
      }
    });

    test('maps of other types than the JSON decoder makes', () {
      for (final entry in <Map<dynamic, dynamic>>[
        <dynamic, dynamic>{'id': 'x'},
        <dynamic, dynamic>{'id': 'x', 1: 'y'},
        <dynamic, dynamic>{'id': 'x', 'trigger': <dynamic, dynamic>{}},
        {'id': 'x', 'trigger': <String, Object?>{}},
      ]) {
        expect(
          hasError(entry),
          const InAppMessagesParser().parseMap([entry]).isEmpty,
          reason: '$entry',
        );
      }
    });

    test('every field left out', () {
      for (final place in fullPlaces) {
        final name = place.last;
        if (name is! String) continue;
        final copy = jsonDecode(jsonEncode(fullMessage)) as Map;
        dynamic parent = copy;
        for (final step in place.take(place.length - 1)) {
          parent = parent[step];
        }
        (parent as Map).remove(name);
        expectSameVerdict(copy, 'without $place');
      }
    });

    test('messages with random changes', () {
      final random = Random(1);
      var read = 0;
      const rounds = 4000;
      for (var i = 0; i < rounds; i++) {
        Object? message = fullMessage;
        for (var changes = 1 + random.nextInt(3); changes > 0; changes--) {
          final possible = places(message).toList();
          if (possible.isEmpty) break;
          message = replaced(
            message,
            possible[random.nextInt(possible.length)],
            wrongValues[random.nextInt(wrongValues.length)],
          );
        }
        expectSameVerdict(message, jsonEncode(message));
        if (!packageSkips(message)) {
          read++;
          checkMessages([message, message]);
        }
      }
      expect(read, inInclusiveRange(rounds ~/ 20, rounds * 19 ~/ 20));
    });

    test('every choice of every list of choices', () {
      for (final place in fullPlaces) {
        final type = typeAt(place);
        if (type is! ChoiceType) continue;
        for (final value in type.values) {
          expectPackageReads(
            jsonEncode([replaced(fullMessage, place, value)]),
          );
          expect(
            packageSkips(replaced(fullMessage, place, value.toUpperCase())),
            isTrue,
            reason: '$place',
          );
        }
      }
    });
  });

  group('nothing gets lost', () {
    final example = File(
      '../../../packages/remote_in_app_messaging/example/assets/'
      'remote_messages.json',
    );
    for (final file in [...samples('valid'), example]) {
      test(file.uri.pathSegments.last, () {
        expectPackageReads(file.readAsStringSync());
      });
    }

    test('every field set to a value that is not the default', () {
      expectPackageReads(jsonEncode([fullMessage]));
    });

    test('expectPackageReads notices every kind of loss', () {
      String? problem(Object? document) =>
          packageReadProblem(jsonEncode(document));

      expect(packageReadProblem('{'), contains('not JSON'));
      expect(problem({'messages': null}), contains('no list'));
      expect(
        problem([
          {'id': 'a'},
          {'id': ''},
        ]),
        contains('messages[1]'),
      );
      expect(
        problem([
          {
            'id': 'a',
            'variants': [
              {'weight': 0.5},
            ],
          },
        ]),
        'messages[0].variants[0].weight is 0.5 in the document, but the '
        'package read 0.',
      );
    });

    test('the field table is the same as the fields of the package', () {
      final read = jsonDecode(
        jsonEncode(
          const InAppMessagesParser().parse(jsonEncode([fullMessage])).single,
        ),
      );
      void compare(FieldType type, Object? value, String path) {
        if (type is ObjectListType) {
          return compare(type.item, (value! as List).first, '$path[0]');
        }
        if (type is! ObjectType) return;
        final object = value! as Map;
        final names = object.keys.toSet();
        expect(
          names.difference(type.fields.keys.toSet()),
          isEmpty,
          reason:
              'The package has fields in "$path" that the dashboard does not '
              'know. Add them to shared/lib/src/fields.dart, to the samples, '
              'to the editor and to docs/message-fields.md.',
        );
        expect(
          type.fields.keys.toSet().difference(names.cast<String>()),
          isEmpty,
          reason:
              'shared/lib/src/fields.dart has fields in "$path" that the '
              'package does not know.',
        );
        for (final MapEntry(:key, value: child) in type.fields.entries) {
          compare(child, object[key], path.isEmpty ? key : '$path.$key');
        }
      }

      compare(messageFields, read, '');
    });

    test('the choices are the same as those of the package', () {
      String plain(String name) => name.replaceAll('_', '').toLowerCase();
      for (final (place, values) in [
        (['layout'], IamLayout.values),
        (['trigger', 'type'], IamTriggerType.values),
        (['targeting', 'rules', 0, 'op'], IamRuleOp.values),
        (['frequency', 'dismissBehavior'], IamDismissBehavior.values),
        (_content(['primaryCta', 'action']), IamActionType.values),
        (_content(['style', 'imageFit']), IamBoxFit.values),
        (_content(['style', 'textAlign']), IamTextAlign.values),
        (
          _content(['style', 'crossAxisAlignment']),
          IamCrossAxisAlignment.values,
        ),
        (
          _content(['style', 'closeButtonAlignment', 'named']),
          IamNamedAlignment.values,
        ),
        (
          _content(['style', 'titleStyle', 'fontWeight']),
          IamFontWeight.values,
        ),
        (_content(['style', 'titleStyle', 'fontStyle']), IamFontStyle.values),
        (
          _content(['primaryCta', 'style', 'iconAlignment']),
          IamCtaIconAlignmentJson.values,
        ),
      ]) {
        expect(
          (typeAt(place)! as ChoiceType).values.map(plain),
          values.cast<Enum>().map((value) => plain(value.name)),
          reason: '$place',
        );
      }
    });
  });

  test('docs/message-fields.md names every field and every choice', () {
    final docs = File('../docs/message-fields.md').readAsStringSync();
    final missing = <String>{};
    void check(FieldType type) {
      switch (type) {
        case ObjectType(:final fields):
          missing.addAll(
            fields.keys.where((name) => !docs.contains('`$name`')),
          );
          fields.values.forEach(check);
        case ObjectListType(:final item):
          check(item);
        case ChoiceType(:final values):
          missing.addAll(values.where((value) => !docs.contains('`$value`')));
        case _:
      }
    }

    check(messageFields);
    // The docs write these as a range.
    missing.removeAll([
      for (var weight = 200; weight < 900; weight += 100) 'w$weight',
    ]);
    expect(missing, isEmpty);
  });

  test('the valid samples cover every field and every choice', () {
    final seen = <String>{};
    void visit(FieldType type, Object? value, String path) {
      if (value == null) return;
      seen.add(path);
      switch (type) {
        case ObjectType(:final fields):
          (value as Map).forEach((key, child) {
            final field = fields[key];
            if (field == null) {
              seen.add('$path (unknown field)');
            } else {
              visit(field, child, '$path.$key');
            }
          });
        case ObjectListType(:final item):
          for (final child in value as List) {
            visit(item, child, '$path[]');
          }
        case ChoiceType():
          seen.add('$path=$value');
        case _:
      }
    }

    final wanted = <String>{};
    void want(FieldType type, String path) {
      wanted.add(path);
      switch (type) {
        case ObjectType(:final fields):
          fields.forEach((name, field) => want(field, '$path.$name'));
        case ObjectListType(:final item):
          want(item, '$path[]');
        case ChoiceType(:final values):
          // Both buttons and all texts share their choices with each other.
          final name = path.split('.').last;
          if (!['fontWeight', 'fontStyle'].contains(name)) {
            if (path.contains('Cta') && name == 'iconAlignment') return;
            if (path.contains('secondaryCta')) return;
            wanted.addAll(values.map((value) => '$path=$value'));
          }
        case _:
      }
    }

    for (final file in samples('valid')) {
      for (final message in messagesOf(jsonDecode(file.readAsStringSync()))) {
        visit(messageFields, message, '');
      }
    }
    want(messageFields, '');
    const style = '.variants[].content.style';
    const button = '.variants[].content.primaryCta.style';
    final weights =
        typeAt(_content(['style', 'titleStyle', 'fontWeight']))! as ChoiceType;
    wanted.addAll([
      for (final value in weights.values) '$style.titleStyle.fontWeight=$value',
      for (final value in ['normal', 'italic'])
        '$style.bodyStyle.fontStyle=$value',
      for (final value in ['start', 'end']) '$button.iconAlignment=$value',
      for (final level in [
        '',
        '.trigger',
        '.targeting',
        '.frequency',
        '.variants[]',
        '.variants[].content',
        '.variants[].content.primaryCta',
        button,
        '$button.textStyle',
        '$button.padding',
        '$button.minimumSize',
        '$button.borderRadius',
        '$button.border',
        style,
        '$style.padding',
        '$style.closeButtonAlignment',
      ])
        '$level (unknown field)',
    ]);
    expect(wanted.difference(seen), isEmpty);
  });

  test('a message is live exactly when the engine lets it through', () async {
    const dates = [
      null,
      '2026-01-01T00:00:00Z',
      '2026-01-01T07:00:00+07:00',
      '2026-01-01T00:00:00.000001Z',
      '2025-12-31',
      '2026-01-01T00:00:00',
      '2026-06-01T00:00:00Z',
    ];
    final moments = [
      for (final date in dates.whereType<String>())
        for (final shift in [-1, 0, 1])
          DateTime.parse(date).add(Duration(microseconds: shift)),
    ];
    for (final enabled in [null, true, false]) {
      for (final startAt in dates) {
        for (final endAt in dates) {
          final raw = {
            'id': 'x',
            'enabled': enabled,
            'startAt': startAt,
            'endAt': endAt,
            'variants': [<String, Object?>{}],
          };
          final messages = const InAppMessagesParser().parseMap([raw]);
          for (final now in moments) {
            final shown =
                await InAppMessagingEngine(
                  stateStore: InMemoryIamStateStore(),
                  now: () => now,
                ).evaluate(
                  messages: messages,
                  triggerCtx: const IamTriggerContext.launch(),
                  user: const IamUserContext(),
                  globallyEnabled: true,
                );
            expect(
              messageStatus(raw, now) == MessageStatus.live,
              shown != null,
              reason: '$raw at $now',
            );
          }
        }
      }
    }
  });

  group('warnings read values the way the package does', () {
    List<String> codes(Map<String, dynamic> message) => [
      for (final issue in checkMessage({'id': 'x', ...message})) issue.code,
    ];

    test('colors', () {
      for (final color in [
        '#112233',
        '112233',
        '#80112233',
        '#FFF',
        'red',
        '#1122334',
        '#11 2233',
        ' #112233 ',
        '#GG2233',
        '##112233',
        '0x112233',
        'aabbCC',
        '#',
        '+12345',
        '-12345',
        '#+1234567',
      ]) {
        expect(
          codes({
            'variants': [
              {
                'content': {
                  'title': 'x',
                  'style': {'backgroundColor': color},
                },
              },
            ],
          }).contains('color_invalid'),
          parseIamColor(color) == null,
          reason: color,
        );
      }
    });

    test('app versions', () {
      const versions = [
        '1',
        '1.0',
        '1.2.3',
        '1.10',
        'v1.2',
        '2.0.0-beta',
        '1.2+45',
        '0',
        '1..2',
        ' 3 ',
        '1.2.3.4',
        'x',
      ];
      for (final min in versions) {
        for (final max in versions) {
          expect(
            codes({
              'targeting': {'minAppVersion': min, 'maxAppVersion': max},
            }).contains('min_above_max'),
            compareSemver(min, max) > 0,
            reason: '$min to $max',
          );
        }
      }
    });
  });
}

List<Object> _content(List<Object> rest) => ['variants', 0, 'content', ...rest];

/// The type the field table gives to the field at [place], or null when the
/// place is inside a free value.
FieldType? typeAt(List<Object> place) {
  FieldType? type = messageFields;
  for (final step in place) {
    type = switch (type) {
      ObjectType(:final fields) => fields[step],
      ObjectListType(:final item) => item,
      _ => null,
    };
  }
  return type;
}
