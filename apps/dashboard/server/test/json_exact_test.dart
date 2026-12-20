import 'dart:convert';
import 'dart:math';

import 'package:iam_dashboard_server/src/http.dart';
import 'package:iam_dashboard_server/src/json_exact.dart';
import 'package:test/test.dart';

List<String> problems(String text) => [
  for (final issue in parseWithProblems(text).problems.values)
    '${issue.code} ${issue.path}',
];

Matcher refused(int status) =>
    throwsA(isA<ApiError>().having((e) => e.status, 'status', status));

void main() {
  test('accepts every number Dart holds exactly', () {
    for (final number in [
      '0', '-0', '1', '1.0', '1.50', '-0.0', '1e2', '1E+2', '0.1', '1e-7', //
      '0.30000000000000004', '5e-324', '1.7976931348623157e308', '0e999',
      '9007199254740993', '9223372036854775807', '-9223372036854775808',
      '100000000000000000000.0',
    ]) {
      expect(problems('{"a":$number}'), isEmpty, reason: number);
    }
  });

  test('refuses numbers that would change, and names the place', () {
    for (final number in [
      '9223372036854775808', '18446744073709551616', '1e999', '-1e999', //
      '0.1000000000000000055', '1e-999', '123456789.12345678901',
      '4.9406564584124654e-324', '1e99999999999999999999',
    ]) {
      expect(
        problems('{"messages":[{"a b":[true,$number]}]}'),
        ['inexact_number messages[0]["a b"][1]'],
        reason: number,
      );
    }
  });

  test('refuses a key used twice, also when it is written differently', () {
    expect(problems(r'{"a":{"b":1,"c":"}","b":2}}'), ['duplicate_key a.b']);
    expect(problems(r'{"ab":1,"a\u0062":2}'), ['duplicate_key ab']);
    expect(problems(r'[{"a":1},{"a":1}]'), isEmpty);
    expect(
      problems(r'{"a\"":"\\","b":"{\"b\":1}", "c" : [ ] , "d":{ }}'),
      isEmpty,
    );
  });

  test('broken JSON names the line, and never shows the text', () {
    expect(
      () => parseExact('{\n  "a": secret\n}'),
      throwsA(
        isA<ApiError>()
            .having((e) => e.code, 'code', 'bad_request')
            .having((e) => e.message, 'message', contains('line 2, column 8'))
            .having((e) => e.message, 'message', isNot(contains('secret'))),
      ),
    );
    for (final text in ['', '{', '"', '[1,]', '{"a"}', r'"\', '01', 'nul']) {
      expect(() => parseExact(text), refused(400), reason: text);
    }
  });

  test('refuses deep nesting without running out of stack', () {
    String nested(int depth) => '[' * depth + ']' * depth;
    expect(parseExact(nested(64)), isA<List<Object?>>());
    expect(() => parseExact(nested(65)), refused(400));
    expect(() => parseExact(nested(2000000)), refused(400));
    expect(() => parseExact('{"a":' * 1000000), refused(400));
    expect(parseExact('"${'[' * 100}"'), '[' * 100);
  });

  test('a long number takes no longer than a long text', () {
    final clock = Stopwatch()..start();
    expect(problems('{"a":1.1${'0' * 20000}1}'), ['inexact_number a']);
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
    // As large as an import may be.
    const size = 5 * 1024 * 1024;
    expect(problems('1.1${'0' * size}'), isEmpty);
    expect(problems('1.0${' ' * size}'), isEmpty);
    for (final text in [
      '1' * size,
      '-0.${'0' * size}1',
      '0.${'3' * size}',
      '1e${'9' * size}',
    ]) {
      expect(problems(text), ['inexact_number ']);
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
  });

  test('many problems below a long key stay small', () {
    final found = parseWithProblems(
      '{"${'k' * 60000}":[${List.filled(10000, '1e999').join(',')}]}',
    ).problems.values;
    expect(found, hasLength(maxProblems));
    expect(found.last.path.length, lessThan(200));
    expect(found.last.path, endsWith('[99]'));
  });

  test('refuses more objects than the memory is made for', () {
    String list(int length) => '[${List.filled(length, '{}').join(',')}]';
    expect(parseExact(list(199999)), hasLength(199999));
    expect(() => parseExact(list(200000)), refused(400));
  });

  group('restoreNumbers', () {
    String restore(String stored, String sent) {
      final json = parseWithProblems(sent);
      final value = restoreNumbers(
        jsonDecode(stored),
        json.value,
        json.problems,
      );
      final left = [for (final issue in json.problems.values) issue.path];
      return '${jsonEncode(value)}${left.join()}';
    }

    test('puts back what a browser rounded', () {
      expect(
        restore(
          '{"a":1.0,"big":9007199254740993,"max":9223372036854775807}',
          '{"a":1,"big":9007199254740992,"max":9223372036854776000}',
        ),
        '{"a":1.0,"big":9007199254740993,"max":9223372036854775807}',
      );
    });

    test('keeps real changes', () {
      expect(restore('{"a":1.0,"b":5}', '{"a":2,"b":5.5}'), '{"a":2,"b":5.5}');
      // Not a value a browser can hold, so not a rounded one.
      expect(
        restore('[9007199254740992]', '[9007199254740993]'),
        '[9007199254740993]',
      );
      expect(restore('{"a":1.0}', '{"b":1,"a":"1"}'), '{"b":1,"a":"1"}');
    });

    test('knows how a browser writes a large number', () {
      // JavaScript writes the shortest digits that give the same double.
      expect(
        restore('{"a":1234567890123456789}', '{"a":1234567890123456800}'),
        '{"a":1234567890123456789}',
      );
      // A browser writes this one as 1152921504606847000.
      expect(
        restore('{"a":1152921504606846977}', '{"a":1152921504606846976}'),
        '{"a":1152921504606846976}',
      );
      final random = Random(1);
      int below(int bits) => random.nextInt(1 << bits);
      for (var i = 0; i < 20000; i++) {
        // 54 to 63 bits, as many of each length.
        final size = 53 + random.nextInt(10);
        final number =
            ((1 << size) | (below(31) << 31 | below(31)) & ((1 << size) - 1)) *
            (random.nextBool() ? 1 : -1);
        final text = '${number.toDouble()}';
        final sent = text.endsWith('.0')
            ? text.substring(0, text.length - 2)
            : text;
        expect(restore('[$number]', '[$sent]'), '[$number]', reason: sent);
        final other = restore('[$number]', '[${number + 1}]');
        if ('${number + 1}' != sent) expect(other, '[${number + 1}]');
      }
      // From 22 digits on it writes an exponent.
      expect(
        restore('[1000000000000000000000.0]', '[1e+21]'),
        '[${1e21}]',
      );
      expect(
        restore('[100000000000000000000.0]', '[100000000000000000000]'),
        '[${1e20}]',
      );
    });

    test('tells entries apart that look the same once rounded', () {
      const stored = '[9007199254740993,9007199254740992,1.0,1]';
      const sent = '[9007199254740992,9007199254740992,1,1]';
      expect(restore(stored, sent), stored);
    });

    test('a repair never hides another problem', () {
      // The same key twice, with a number that could be repaired.
      expect(restore('{"a":1.0}', '{"a":5,"a":1}'), endsWith('}a'));
      // Two keys that look the same once shortened.
      final key = 'k' * 200;
      expect(
        restore(
          '{"${key}1":9223372036854775807}',
          '{"${key}1":9223372036854776000,"${key}2":9223372036854776000}',
        ),
        contains('…'),
      );
    });

    test('an endless number in a list is refused, not a fault', () {
      expect(
        () => restoreNumbers([1], [double.infinity], {}),
        returnsNormally,
      );
    });

    test('follows list entries that moved', () {
      expect(
        restore(
          '[{"n":1,"v":9007199254740993},{"n":2.0,"v":5}]',
          '[{"n":2,"v":5},{"n":1,"v":9007199254740992}]',
        ),
        '[{"n":2.0,"v":5},{"n":1,"v":9007199254740993}]',
      );
    });

    test('still reports a new number that is too large', () {
      expect(
        restore('{"a":1}', '{"a":1,"b":9223372036854776000}'),
        endsWith('}b'),
      );
    });
  });
}
