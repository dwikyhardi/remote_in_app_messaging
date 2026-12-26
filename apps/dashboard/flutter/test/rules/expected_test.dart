import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_flutter/rules/answers.dart';
import 'package:iam_dashboard_flutter/rules/json_text.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

// The page runs these rules as JavaScript, where 1.0 and 1 are the same
// number. web/tests/rules.test.ts asks rules.js the same questions about every
// sample and compares with the answers that this file keeps in expected.json.

/// 1 June 2026, as milliseconds.
const now = 1780272000000;

/// A date in the time zone of the computer, which differs between computers.
final localTime = RegExp(
  r'\d{1,2} [A-Z][a-z]{2} \d{4}, \d\d:\d\d \(UTC[^)]*\)',
);

const numbers = [
  '16', '16.0', '-1.5', '+5', '.50', '5.', '1e3', '1E-7', '0.1', '3.5', //
  '1e999', '9007199254740993', '0.12345678901234567890', '0x10', 'NaN', '',
];

/// The same questions as `answersFor` in web/tests/rules.test.ts.
Future<Map<String, Object?>> answersFor(String text) async {
  final document = jsonDecode(text);
  final messages = document is Map ? document['messages'] : document;
  if (messages is! List) return {'findLoss': findLoss(text)};
  final maps = [...messages.whereType<Map<String, dynamic>>()];
  final reversed = [...messages.reversed];
  final strings = _strings(document);
  Object? json(String Function() ask) {
    try {
      return jsonDecode(ask());
    } on Object {
      return 'throws';
    }
  }

  return {
    'findLoss': findLoss(text),
    'checkAll': json(() => checkAll(exact(messages))),
    'inspect': [
      for (final message in messages)
        if (message is Map<String, dynamic>)
          [
            for (var i = 0; i < _variants(message); i++)
              json(() => inspect(exact(message), i)),
          ]
        else
          null,
    ],
    'statuses': json(() => statuses(exact(maps), now.toDouble())),
    'diffNew': json(() => diff('null', exact(document))),
    'diffReversed': json(
      () => diff(
        exact(document),
        exact(
          document is Map ? {...document, 'messages': reversed} : reversed,
        ),
      ),
    ),
    'known': json(() => known(exact(maps))),
    'audience': jsonDecode(
      await audience(
        exact({
          'messages': maps,
          'happened': {'type': 'on_launch'},
          'person': {
            'userId': 'user-1',
            'platform': 'android',
            'env': 'production',
            'appVersion': '1.2.0',
            'organizationId': null,
            'roles': <String>[],
            'attributes': <String, Object?>{},
          },
          'now': now,
          'history': <String, Object?>{},
        }),
      ),
    ),
    'dates': {
      for (final text in strings)
        if (readDate(text) case final date?)
          text: _date(jsonDecode(date) as Map<String, dynamic>),
    },
    'colors': {
      for (final text in strings)
        if (text.startsWith('#')) text: colorDigits(text)?.toUpperCase(),
    },
  };
}

/// JSON text that keeps 1e999, like `exactText` of the page.
String exact(Object? value) {
  Object? mark(Object? value) => switch (value) {
    final double number when number.isInfinite =>
      number > 0 ? _endless : '-$_endless',
    final Map<dynamic, dynamic> map => {
      for (final MapEntry(:key, value: child) in map.entries) key: mark(child),
    },
    final List<dynamic> list => [for (final child in list) mark(child)],
    _ => value,
  };
  return jsonEncode(mark(value))
      .replaceAll('"$_endless"', '1e999')
      .replaceAll('"-$_endless"', '-1e999');
}

const _endless = 'endless\u0001';

/// The moment of a date with a zone. One without a zone is read in the zone of
/// the computer, so its sentence says more.
Object? _date(Map<String, dynamic> date) =>
    (date['sentence'] as String).endsWith('(time zone of each phone)')
    ? date['sentence']
    : date['milliseconds'];

/// At least one, so a message without variants is looked at too.
int _variants(Map<String, dynamic> message) => switch (message['variants']) {
  final List<Object?> list when list.isNotEmpty => list.length,
  _ => 1,
};

Set<String> _strings(Object? value) => switch (value) {
  final String text => {text},
  final Map<dynamic, dynamic> map => {
    for (final child in map.values) ..._strings(child),
  },
  final List<dynamic> list => {for (final child in list) ..._strings(child)},
  _ => const {},
};

void main() {
  test('expected.json holds what the rules answer on the Dart VM', () async {
    final files = [
      for (final file in Directory('../samples').listSync(recursive: true))
        if (file is File && file.path.endsWith('.json'))
          file.path.substring('../samples/'.length),
    ]..sort();
    expect(files.length, greaterThan(10));
    final answers = {
      for (final name in files)
        name: await answersFor(File('../samples/$name').readAsStringSync()),
      '(fields)': jsonDecode(fields()),
      '(numbers)': {
        for (final text in numbers)
          text: [readNumber(text, false), readNumber(text, true)],
      },
    };
    final text = '${const JsonEncoder.withIndent(' ').convert(answers)}\n'
        .replaceAll(
          localTime,
          '<local time>',
        );
    final expected = File('test/rules/expected.json');
    if (Platform.environment['UPDATE_EXPECTED'] == '1') {
      expected.writeAsStringSync(text);
    }
    expect(
      expected.existsSync() && expected.readAsStringSync() == text,
      isTrue,
      reason:
          'test/rules/expected.json is out of date: the rules or the samples '
          'changed. Write it again with `UPDATE_EXPECTED=1 fvm flutter test '
          'test/rules` in apps/dashboard/flutter, look at the difference, '
          'then run web/tests/rules.test.ts.',
    );
  });
}
