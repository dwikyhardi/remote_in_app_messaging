import 'dart:convert';

/// A place in decoded JSON. It is a list of map keys and list
/// positions, such as `['variants', 0, 'content', 'title']`.
typedef JsonPath = List<Object>;

/// The same form the checks use for `Issue.path`.
String pathText(JsonPath path) {
  final text = StringBuffer();
  for (final part in path) {
    text.write(part is int ? '[$part]' : '${text.isEmpty ? '' : '.'}$part');
  }
  return '$text';
}

JsonPath parsePath(String text) => [
  for (final part in RegExp(r'\[(\d+)\]|[^.\[\]]+').allMatches(text))
    if (part[1] case final index?) int.parse(index) else part[0]!,
];

Object? getAt(Object? root, JsonPath path) {
  var value = root;
  for (final part in path) {
    if (part is String && value is Map) {
      value = value[part];
    } else if (part is int && value is List && part < value.length) {
      value = value[part];
    } else {
      return null;
    }
  }
  return value;
}

/// A finite number, or null when [text] is none or has more digits than a
/// number can keep. Whole numbers become an int, so `16.0` is
/// written as `16`.
num? parseNumber(String text, {bool whole = false}) {
  final written = whole
      ? RegExp(r'^[-+]?\d+$')
      : RegExp(r'^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$');
  if (!written.hasMatch(text.trim())) return null;
  if (!_isExact(text.trim())) return null;
  final number = num.parse(text.trim());
  return _isWhole(number) ? number.toInt() : number;
}

// Above 2^53 a browser no longer holds every whole number.
bool _isWhole(num number) =>
    number.isFinite &&
    number == number.roundToDouble() &&
    number.abs() <= 9007199254740992;

/// Says where `jsonDecode` would change [text], which is valid JSON, without a
/// word. Null when it keeps everything.
// shortcut: the server has the same checks in json_exact.dart, move them to the
// shared package when one of the two has to change.
String? findLoss(String text) {
  final token = RegExp(
    r'"[^"\\]*(?:\\.[^"\\]*)*"|[{}\[\],:]|[^\s{}\[\],:"]+',
  );
  String short(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';
  // The keys so far of every object around the current place.
  final open = <Set<Object?>>[];
  var before = '';
  for (final match in token.allMatches(text)) {
    final part = match[0]!;
    String line() =>
        'on line ${'\n'.allMatches(text.substring(0, match.start)).length + 1}';
    switch (part[0]) {
      case '{' || '[':
        open.add({});
      case '}' || ']':
        open.removeLast();
      case ':':
        final key = jsonDecode(before);
        if (!open.last.add(key)) {
          return 'The key "${short('$key')}" ${line()} is used twice in the '
              'same object. Remove one of them.';
        }
      case ',' || '"' || 't' || 'f' || 'n':
        break;
      default:
        if (!_isExact(part)) {
          return 'The number ${short(part)} ${line()} has more digits than can '
              'be kept. Shorten it, or put it in quotes.';
        }
    }
    before = part;
  }
  return null;
}

/// Whether reading [number] keeps all its digits, also in a browser, where
/// every number is a double.
bool _isExact(String number) =>
    _digits(number) == _digits('${num.tryParse(number)?.toDouble()}');

/// Two decimal numbers are equal exactly when this text is the same.
String _digits(String number) {
  final parts = RegExp(
    r'^([+-]?)(\d*)\.?(\d*)(?:[eE]([+-]?\d+))?$',
  ).firstMatch(number);
  if (parts == null) return number; // Infinity
  final all = '${parts[2]}${parts[3]}'.replaceFirst(RegExp('^0+'), '');
  final digits = all.replaceFirst(RegExp(r'0+$'), '');
  if (digits.isEmpty) return '0';
  final exponent =
      BigInt.parse(parts[4] ?? '0') +
      BigInt.from(all.length - digits.length - parts[3]!.length);
  return '${parts[1] == '-' ? '-' : ''}${digits}e$exponent';
}
