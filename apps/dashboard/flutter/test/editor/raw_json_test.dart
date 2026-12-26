import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_flutter/rules/format.dart';
import 'package:iam_dashboard_flutter/rules/json_text.dart';

void main() {
  test('paths are written like Issue.path', () {
    const path = ['variants', 0, 'content', 'title'];
    expect(pathText(path), 'variants[0].content.title');
    expect(parsePath('variants[0].content.title'), path);
    expect(parsePath(''), isEmpty);
    final doc = jsonDecode('{"variants":[{"content":{"title":"Hi"}}]}');
    expect(getAt(doc, path), 'Hi');
    for (final wrong in [
      ['variants', 1],
      ['variants', 'x'],
      ['variants', 0, 'content', 'title', 'x'],
    ]) {
      expect(getAt(doc, wrong), isNull, reason: '$wrong');
    }
  });

  test('reads only numbers that JSON can hold', () {
    expect(parseNumber('16.0'), isA<int>());
    expect(parseNumber('-1.5'), -1.5);
    expect(parseNumber('3', whole: true), 3);
    expect(parseNumber('3.5', whole: true), isNull);
    expect(parseNumber('+5'), 5);
    expect(parseNumber('.50'), 0.5);
    expect(parseNumber('5.'), 5);
    for (final text in [
      '',
      '-',
      '1e',
      'NaN',
      'Infinity',
      '1e999',
      '0x10',
      '1' * 30,
      '0.12345678901234567890',
      // More than a browser keeps.
      '9007199254740993',
    ]) {
      expect(parseNumber(text), isNull, reason: text);
    }
  });

  test('finds what reading JSON would change', () {
    for (final text in [
      r'{"a":1,"b":{"a":"\"a\":{"},"c":[{"a":1},{"a":-0.50}],"d":[],"e":{}}',
      '[1.0, 1e3, 1.5E-7, 123456789012, 0, true, null, "1e999"]',
      '{"1":{"x":"x"},"x":["x","x"]}',
    ]) {
      jsonDecode(text);
      expect(findLoss(text), isNull, reason: text);
    }
    for (final (text, part) in [
      ('{"a":1,"a":1}', 'The key "a" on line 1 is used twice'),
      (
        r'{"a":1,'
            '\n'
            r'"\u0061":1}',
        'The key "a" on line 2',
      ),
      ('{"x":[{"y":{}},\n{"y":1,"z":[{}],"y":2}]}', 'The key "y" on line 2'),
      ('[\n123456789012345678901234567890]', 'The number 1234567890'),
      ('[1e999]', 'The number 1e999 on line 1'),
      ('[0.12345678901234567890]', 'The number 0.1234'),
    ]) {
      jsonDecode(text);
      expect(findLoss(text), contains(part), reason: text);
    }
  });

  test('names the time zone of a date', () {
    final local = DateTime.utc(2026, 1, 31, 9).toLocal();
    final text = describeDate('2026-01-31T09:00:00Z');
    expect(text, contains(local.timeZoneName));
    expect(
      text,
      matches(r'^2026-0[12]-\d\d \d\d:\d\d \(.*UTC[+-]\d\d:\d\d\)$'),
    );
    expect(
      describeDate('2026-01-31T09:00:00'),
      '2026-01-31 09:00, in the time zone of each phone',
    );
    expect(describeDate('soon'), 'soon');
  });
}
