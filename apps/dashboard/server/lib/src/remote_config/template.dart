import 'dart:convert';

import 'remote_config.dart';

// https://firebase.google.com/docs/remote-config/quotas-limits
const maxParameters = 3000;
const maxKeyChars = 256;
// shortcut: counts UTF-16 units of the client template only, while the limit is
// per project. Read the server template too if pushes are refused below it.
const maxTotalValueChars = 1000000;

typedef TemplateChange = ({
  String text,
  bool parameterExists,
  String? group,
  String? before,
  List<String> conditions,
  int totalChars,
});

/// Sets the default value of [parameter] in the raw template [json].
///
/// The new value is spliced into the text, so everything else goes back to
/// Google exactly as it came, including numbers Dart cannot hold.
TemplateChange changeParameter(String json, String parameter, String value) {
  final template = _parse(json);
  final topLevel = _object(template, 'parameters');
  final groups = _object(template, 'parameterGroups');
  final places = <String?, Map<String, dynamic>>{
    null: topLevel,
    for (final name in groups.keys)
      name: _object(_object(groups, name), 'parameters'),
  };

  String? group;
  Map<String, dynamic>? existing;
  var count = 0;
  var totalChars = value.length;
  for (final MapEntry(key: place, value: parameters) in places.entries) {
    count += parameters.length;
    for (final name in parameters.keys) {
      final entry = _object(parameters, name);
      totalChars += _valueChars(_object(entry, 'defaultValue'));
      totalChars += _valueChars(_object(entry, 'conditionalValues'));
      if (name == parameter) {
        group = place;
        existing = entry;
      }
    }
  }

  final before = existing == null
      ? null
      : _replaceableValue(existing, parameter);
  totalChars -= before?.length ?? 0;
  if (existing == null) _checkNewParameter(parameter, count + 1);
  if (totalChars > maxTotalValueChars) {
    throw RemoteConfigException(
      'too_large',
      'With this change, all Remote Config values together would have '
          '$totalChars characters. Firebase allows $maxTotalValueChars. '
          'Remove old messages or other parameters first.',
    );
  }

  return (
    text: _splice(json, template, parameter, existing, group, value),
    parameterExists: existing != null,
    group: group,
    before: before,
    conditions: existing == null
        ? const []
        : _object(existing, 'conditionalValues').keys.toList(),
    totalChars: totalChars,
  );
}

Map<String, dynamic> _parse(String json) {
  try {
    if (jsonDecode(json) case final Map<String, dynamic> template) {
      return template;
    }
  } on FormatException {
    // Handled below, without the text of the template.
  }
  throw _unreadable;
}

const _unreadable = RemoteConfigException(
  'unreachable',
  'Google sent a Remote Config template this dashboard cannot read, so '
      'nothing was changed. Try again later.',
);

Map<String, dynamic> _object(Map<String, dynamic> parent, String key) {
  if (!parent.containsKey(key)) return const {};
  if (parent[key] case final Map<String, dynamic> object) return object;
  throw _unreadable;
}

int _valueChars(Object? node) => switch (node) {
  final Map<String, dynamic> map => map.entries.fold(0, (sum, entry) {
    final value = entry.value;
    return sum +
        (entry.key == 'value' && value is String
            ? value.length
            : _valueChars(value));
  }),
  final List<dynamic> list => list.fold(0, (sum, e) => sum + _valueChars(e)),
  _ => 0,
};

/// The text the default value holds now, or null when it holds none. Throws
/// when the dashboard must not replace it.
String? _replaceableValue(Map<String, dynamic> entry, String parameter) {
  final type = entry['valueType'];
  if (type == 'BOOLEAN' || type == 'NUMBER') {
    throw RemoteConfigException(
      'rejected',
      'The parameter "$parameter" holds a ${'$type'.toLowerCase()} in '
          'Firebase, so it cannot hold messages. Choose another parameter '
          'name, or change its type to JSON in the Firebase console.',
    );
  }
  final defaultValue = _object(entry, 'defaultValue');
  if (defaultValue.containsKey('value')) {
    if (defaultValue['value'] case final String value) return value;
    throw _unreadable;
  }
  // Google stops the experiment or rollout, or deletes the personalization,
  // when its value is replaced by plain text.
  if (defaultValue.keys.any((key) => key != 'useInAppDefault')) {
    throw RemoteConfigException(
      'rejected',
      'The default value of "$parameter" belongs to an experiment, a rollout '
          'or a personalization in Firebase, and replacing it would stop '
          'that. End it in the Firebase console first, or choose another '
          'parameter name.',
    );
  }
  return null;
}

void _checkNewParameter(String parameter, int count) {
  if (parameter.length > maxKeyChars) {
    throw RemoteConfigException(
      'too_large',
      'The parameter name has ${parameter.length} characters. Firebase '
          'allows $maxKeyChars.',
    );
  }
  if (!parameter.startsWith(RegExp('[A-Za-z_]'))) {
    throw const RemoteConfigException(
      'rejected',
      'A parameter name must start with a letter from A to Z or an '
          'underscore.',
    );
  }
  if (count > maxParameters) {
    throw RemoteConfigException(
      'too_large',
      'Adding this parameter would make $count parameters in the Firebase '
          'project. Firebase allows $maxParameters. Remove one that is no '
          'longer used, or choose one that exists.',
    );
  }
}

String _splice(
  String json,
  Map<String, dynamic> template,
  String parameter,
  Map<String, dynamic>? existing,
  String? group,
  String value,
) {
  final newValue = '{"value":${jsonEncode(value)}}';
  if (existing == null) {
    final entry = '{"defaultValue":$newValue,"valueType":"JSON"}';
    return template.containsKey('parameters')
        ? _addMember(json, ['parameters'], parameter, entry)
        : _addMember(
            json,
            [],
            'parameters',
            '{${jsonEncode(parameter)}:$entry}',
          );
  }
  final path = [
    if (group != null) ...['parameterGroups', group],
    'parameters',
    parameter,
  ];
  if (!existing.containsKey('defaultValue')) {
    return _addMember(json, path, 'defaultValue', newValue);
  }
  final hasValue = _object(existing, 'defaultValue').containsKey('value');
  final (start, end) = _find(json, [
    ...path,
    'defaultValue',
    if (hasValue) 'value',
  ]);
  return json.replaceRange(start, end, hasValue ? jsonEncode(value) : newValue);
}

String _addMember(String json, List<String> path, String key, String value) {
  final (start, end) = _find(json, path);
  final comma = _members(json, start).isEmpty ? '' : ',';
  return json.replaceRange(
    end - 1,
    end - 1,
    '$comma${jsonEncode(key)}:$value',
  );
}

// The functions below only find positions. They rely on [_parse] having
// accepted the text first.

/// Start and end of the value at [path]. An empty path is the whole object.
(int, int) _find(String json, List<String> path) {
  final start = json.indexOf('{');
  var span = (start, _valueEnd(json, start));
  for (final key in path) {
    span = _members(json, span.$1)[key]!;
  }
  return span;
}

/// Start and end of each member's value in the object that opens at [open].
Map<String, (int, int)> _members(String json, int open) {
  final members = <String, (int, int)>{};
  var at = _skipSpace(json, open + 1);
  while (json[at] != '}') {
    final keyEnd = _stringEnd(json, at);
    final key = jsonDecode(json.substring(at, keyEnd)) as String;
    final start = _skipSpace(json, json.indexOf(':', keyEnd) + 1);
    final end = _valueEnd(json, start);
    members[key] = (start, end);
    at = _skipSpace(json, end);
    if (json[at] == ',') at = _skipSpace(json, at + 1);
  }
  return members;
}

int _skipSpace(String json, int at) => json.indexOf(RegExp(r'\S'), at);

int _stringEnd(String json, int at) {
  var i = at + 1;
  while (json[i] != '"') {
    i += json[i] == r'\' ? 2 : 1;
  }
  return i + 1;
}

int _valueEnd(String json, int at) {
  if (json[at] == '"') return _stringEnd(json, at);
  if (json[at] != '{' && json[at] != '[') {
    return json.indexOf(RegExp(r'[\s,\]}]'), at);
  }
  var depth = 0;
  var i = at;
  do {
    switch (json[i]) {
      case '"':
        i = _stringEnd(json, i);
        continue;
      case '{' || '[':
        depth++;
      case '}' || ']':
        depth--;
    }
    i++;
  } while (depth > 0);
  return i;
}
