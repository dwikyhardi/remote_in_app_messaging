import 'dart:convert';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

import 'http.dart';

const maxJsonDepth = 64;

/// Each takes some 250 bytes of memory, even an empty one that takes 3 bytes
/// in a file. Real messages in the largest file have about a quarter of this.
const _maxObjects = 200000;

/// A decoded document, and the first [maxProblems] places where decoding
/// changed it, by kind and path.
typedef ExactJson = ({Object? value, Map<String, Issue> problems});

/// Decodes [text] and refuses it when storing the result would change it.
Object? parseExact(String text) {
  final json = parseWithProblems(text);
  if (json.problems.isNotEmpty) throw inexactError(json.problems.values);
  return json.value;
}

ApiError inexactError(Iterable<Issue> problems) => ApiError.invalid(
  'This cannot be stored without changing it: ${problems.first.message}',
  problems,
);

ExactJson parseWithProblems(String text) {
  final (:depth, :objects) = _measure(text);
  if (depth > maxJsonDepth) {
    throw const ApiError.badRequest(
      'The JSON is nested deeper than $maxJsonDepth levels.',
    );
  }
  if (objects > _maxObjects) {
    throw const ApiError.badRequest(
      'The JSON has more than $_maxObjects objects and lists.',
    );
  }
  final Object? value;
  try {
    value = jsonDecode(text);
  } on FormatException catch (error) {
    final offset = error.offset;
    if (offset == null || offset > text.length) {
      throw const ApiError.badRequest('This is not valid JSON.');
    }
    final before = text.substring(0, offset);
    final line = '\n'.allMatches(before).length + 1;
    final column = offset - before.lastIndexOf('\n');
    throw ApiError.badRequest(
      'This is not valid JSON. Look near line $line, column $column.',
    );
  }
  return (value: value, problems: (_Scanner(text)..value()).problems);
}

({int depth, int objects}) _measure(String text) {
  var depth = 0;
  var deepest = 0;
  var objects = 0;
  var inString = false;
  for (var at = 0; at < text.length; at++) {
    switch (text.codeUnitAt(at)) {
      case 0x5C when inString: // backslash
        at++;
      case 0x22: // quote
        inString = !inString;
      case 0x5B || 0x7B when !inString: // [ {
        objects++;
        if (++depth > deepest) deepest = depth;
      case 0x5D || 0x7D when !inString: // ] }
        depth--;
    }
  }
  return (depth: deepest, objects: objects);
}

final _plainKey = RegExp(r'^[A-Za-z0-9_-]+$');

/// A longer key is cut in a path: it can be as large as the whole document.
const _maxKeyLength = 100;

String _pathText(List<Object> steps) {
  final path = StringBuffer();
  for (final step in steps) {
    if (step is int) {
      path.write('[$step]');
      continue;
    }
    final key = _short(step as String, _maxKeyLength);
    path.write(switch (_plainKey.hasMatch(key)) {
      false => '[${jsonEncode(key)}]',
      true when path.isEmpty => key,
      true => '.$key',
    });
  }
  return '$path';
}

String _short(String text, int length) =>
    text.length <= length ? text : '${text.substring(0, length)}…';

/// Walks JSON text that is known to be valid, and finds what `jsonDecode`
/// changes without saying so.
///
/// Without regular expressions: on a number of some megabytes they run out of
/// stack, or try again at every digit.
class _Scanner {
  _Scanner(this.text);

  static const _space = ' \t\r\n';

  final String text;
  final problems = <String, Issue>{};
  final _path = <Object>[];
  var _at = 0;

  void value() {
    _skipSpace();
    switch (text[_at]) {
      case '{':
        _at++;
        _skipSpace();
        final keys = <String>{};
        while (text[_at] != '}') {
          final key = jsonDecode(_string()) as String;
          _path.add(key);
          if (!keys.add(key)) {
            _problem(
              'duplicate_key',
              'The key "${_short(key, 40)}" is used twice in the same object. '
                  'Remove one of them.',
            );
          }
          _skipSpace();
          _at++; // colon
          value();
          _path.removeLast();
          _skipComma();
        }
        _at++;
      case '[':
        _at++;
        _skipSpace();
        for (var i = 0; text[_at] != ']'; i++) {
          _path.add(i);
          value();
          _path.removeLast();
          _skipComma();
        }
        _at++;
      case '"':
        _string();
      default:
        final start = _at;
        while (_at < text.length && !'$_space,]}'.contains(text[_at])) {
          _at++;
        }
        final word = text.substring(start, _at);
        if (!_isExact(word)) {
          _problem(
            'inexact_number',
            'The number ${_short(word, 40)} has more digits than can be '
                'kept. Shorten it, or put it in quotes.',
          );
        }
    }
  }

  void _skipSpace() {
    while (_at < text.length && _space.contains(text[_at])) {
      _at++;
    }
  }

  void _skipComma() {
    _skipSpace();
    if (text[_at] != ',') return;
    _at++;
    _skipSpace();
  }

  String _string() {
    final start = _at++;
    while (text.codeUnitAt(_at) != 0x22) {
      _at += text.codeUnitAt(_at) == 0x5C ? 2 : 1;
    }
    return text.substring(start, ++_at);
  }

  void _problem(String code, String message) {
    if (problems.length >= maxProblems) return;
    final path = _pathText(_path);
    problems['$code $path'] = Issue(IssueLevel.error, code, path, message);
  }

  static bool _isExact(String word) => switch (word) {
    'true' || 'false' || 'null' => true,
    _ when !word.contains(RegExp('[.eE]')) => int.tryParse(word) != null,
    _ => _canonical(word) == _canonical(double.parse(word).toString()),
  };

  /// Two decimals are the same number exactly when this text is the same.
  static String _canonical(String number) {
    final sign = number.startsWith('-') ? '-' : '';
    final parts = number.substring(sign.length).toLowerCase().split('e');
    final [whole, ...fraction] = parts.first.split('.');
    final decimals = fraction.join();
    final all = '$whole$decimals';
    var start = 0;
    var end = all.length;
    while (start < end && all.codeUnitAt(start) == _zero) {
      start++;
    }
    while (start < end && all.codeUnitAt(end - 1) == _zero) {
      end--;
    }
    if (start == end) return '${sign}0';
    final power = parts.length == 1 ? 0 : int.tryParse(parts[1]) ?? 0;
    final exponent = power - decimals.length + all.length - end;
    return '$sign${all.substring(start, end)}e$exponent';
  }

  static const _zero = 0x30;
}

/// Browsers turn `1.0` into `1` and round integers above 2^53. Returns [sent]
/// with each number that is only the rounded form of its [stored] one put
/// back, and takes the places it repaired out of [problems].
Object? restoreNumbers(
  Object? stored,
  Object? sent,
  Map<String, Issue> problems, {
  List<Object> path = const [],
}) {
  switch (sent) {
    case num():
      if (stored is! num || !_isRoundedForm(stored, sent)) return sent;
      if (problems.isNotEmpty) {
        problems.remove('inexact_number ${_pathText(path)}');
      }
      return stored;
    case Map<String, dynamic>():
      return <String, dynamic>{
        for (final MapEntry(:key, :value) in sent.entries)
          key: restoreNumbers(
            stored is Map ? stored[key] : null,
            value,
            // Two keys can look the same once they are cut, so a problem below
            // one is never taken for repaired.
            key.length > _maxKeyLength ? {} : problems,
            path: [...path, key],
          ),
      };
    case List():
      final old = stored is List ? stored : const <Object?>[];
      final oldContent = [for (final entry in old) _rounded(entry)];
      final byContent = Map.fromIterables(oldContent, old);
      // An entry that stayed is found by its place, one that moved by its
      // content, and one that changed by its place again.
      Object? before(int i, String content) {
        final inPlace = i < old.length ? old[i] : null;
        if (i < old.length && oldContent[i] == content) return inPlace;
        return byContent[content] ?? inPlace;
      }
      return [
        for (final (i, entry) in sent.indexed)
          restoreNumbers(
            before(i, _rounded(entry)),
            entry,
            problems,
            path: [...path, i],
          ),
      ];
    default:
      return sent;
  }
}

bool _isRoundedForm(num stored, num sent) =>
    sent.toDouble() == stored.toDouble() &&
    // JavaScript writes the shortest digits of a number, like Dart does for a
    // double. Any other integer did not come from there: it is a real change.
    (sent is double || '$sent.0' == '${sent.toDouble()}');

// A number such as 1e999 becomes infinite, which JSON cannot hold.
String _rounded(Object? json) =>
    jsonEncode(_withDoubles(json), toEncodable: (endless) => '$endless');

Object? _withDoubles(Object? json) => switch (json) {
  num() => json.toDouble(),
  List() => [for (final entry in json) _withDoubles(entry)],
  Map() => {
    for (final entry in json.entries)
      entry.key.toString(): _withDoubles(entry.value),
  },
  _ => json,
};
