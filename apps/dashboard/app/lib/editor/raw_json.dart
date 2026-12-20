import 'dart:convert';

/// Reads and changes raw decoded JSON. A path is a list of map keys and list
/// positions, such as `['variants', 0, 'content', 'title']`.
typedef JsonPath = List<Object>;

/// The order the keys of a map had in the file, so a key that was cleared and
/// filled in again goes back to its place.
final _fileOrder = Expando<List<String>>();

/// A deep copy that can be changed without touching [value].
Object? cloneJson(Object? value) {
  if (value is Map) {
    final copy = <String, dynamic>{
      for (final MapEntry(:key, :value) in value.entries)
        '$key': cloneJson(value),
    };
    _fileOrder[copy] = _fileOrder[value] ?? copy.keys.toList();
    return copy;
  }
  if (value is List) {
    return <dynamic>[for (final item in value) cloneJson(item)];
  }
  return value;
}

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

/// Sets one value. Objects missing on the way are added, and a value of the
/// wrong type on the way is replaced.
void setAt(Map<String, dynamic> root, JsonPath path, Object? value) {
  Object? parent = root;
  for (final (i, part) in path.take(path.length - 1).indexed) {
    final child = getAt(parent, [part]);
    final fits = path[i + 1] is int ? child is List : child is Map;
    if (!fits) _put(parent, part, <String, dynamic>{});
    parent = getAt(parent, [part]);
  }
  _put(parent, path.last, value);
}

/// Removes one value, and every object this leaves empty. An empty button or
/// variant stays, because it still means something.
void removeAt(Map<String, dynamic> root, JsonPath path) {
  const keep = {'content', 'primaryCta', 'secondaryCta'};
  var current = path;
  while (current.isNotEmpty) {
    final parentPath = current.sublist(0, current.length - 1);
    final parent = getAt(root, parentPath);
    if (parent is List) {
      parent.removeAt(current.last as int);
      return;
    }
    if (parent is! Map || !parent.containsKey(current.last)) return;
    parent.remove(current.last);
    if (parent.isNotEmpty || parentPath.isEmpty) return;
    if (parentPath.last is int || keep.contains(parentPath.last)) return;
    current = parentPath;
  }
}

void _put(Object? parent, Object part, Object? value) {
  if (parent is List) {
    parent[part as int] = value;
    return;
  }
  final map = parent! as Map<String, dynamic>;
  final isNew = !map.containsKey(part);
  map[part as String] = value;
  final order = _fileOrder[map] ?? const [];
  if (!isNew || !order.contains(part)) return;
  final sorted = {
    for (final key in order)
      if (map.containsKey(key)) key: map[key],
    ...map,
  };
  map
    ..clear()
    ..addAll(sorted);
}

/// JSON text to show and compare. A number too large for Dart (`1e999`) is
/// read as infinity, which JSON cannot hold, so it is written as a text.
String jsonText(Object? value, {bool pretty = false}) => pretty
    ? const JsonEncoder.withIndent('  ', _unwritable).convert(value)
    : jsonEncode(value, toEncodable: _unwritable);

Object? _unwritable(Object? value) => '$value';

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

String numberText(num number) =>
    _isWhole(number) ? '${number.toInt()}' : '$number';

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

/// Whether reading [number] keeps all its digits.
bool _isExact(String number) =>
    _digits(number) == _digits('${num.tryParse(number)}');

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
