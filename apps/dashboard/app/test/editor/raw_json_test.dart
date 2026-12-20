import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/editor/inputs.dart';
import 'package:iam_dashboard_app/editor/raw_json.dart';

void main() {
  Map<String, dynamic> read(String text) =>
      cloneJson(jsonDecode(text))! as Map<String, dynamic>;

  test('paths are written like Issue.path', () {
    const path = ['variants', 0, 'content', 'title'];
    expect(pathText(path), 'variants[0].content.title');
    expect(parsePath('variants[0].content.title'), path);
    expect(parsePath(''), isEmpty);
  });

  test('a copy does not share anything', () {
    final original = read('{"a":{"b":[1,{"c":2}]}}');
    final copy = cloneJson(original)! as Map<String, dynamic>;
    setAt(copy, ['a', 'b', 1, 'c'], 3);
    expect(jsonEncode(original), '{"a":{"b":[1,{"c":2}]}}');
  });

  test('a cleared field goes back to its place', () {
    final doc = read('{"a":1,"b":2,"c":3}');
    removeAt(doc, ['a']);
    expect(jsonEncode(doc), '{"b":2,"c":3}');
    setAt(doc, ['z'], 0);
    setAt(doc, ['a'], 9);
    expect(jsonEncode(doc), '{"a":9,"b":2,"c":3,"z":0}');
  });

  test('adds missing objects and replaces wrong ones', () {
    final doc = read('{"trigger":"soon","style":null}');
    setAt(doc, ['trigger', 'delayMs'], 5);
    setAt(doc, ['style', 'padding', 'all'], 1);
    expect(
      jsonEncode(doc),
      '{"trigger":{"delayMs":5},"style":{"padding":{"all":1}}}',
    );
  });

  test('removes only objects that this removal left empty', () {
    final doc = read(
      '{"targeting":{},"variants":[{"content":{"style":{"padding":{"all":1},'
      '"titleStyle":{}},"primaryCta":{"label":"x"}}}]}',
    );
    const content = ['variants', 0, 'content'];
    removeAt(doc, [...content, 'style', 'padding', 'all']);
    removeAt(doc, [...content, 'primaryCta', 'label']);
    removeAt(doc, ['targeting', 'roles']);
    expect(
      jsonEncode(doc),
      '{"targeting":{},"variants":[{"content":{"style":{"titleStyle":{}},'
      '"primaryCta":{}}}]}',
    );
    removeAt(doc, [...content, 'style', 'titleStyle', 'color']);
    expect(getAt(doc, [...content, 'style', 'titleStyle']), isEmpty);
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
    ]) {
      expect(parseNumber(text), isNull, reason: text);
    }
    expect(numberText(16), '16');
    expect(numberText(16.0), '16');
    expect(numberText(0.5), '0.5');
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
