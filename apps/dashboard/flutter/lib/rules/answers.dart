/// What the web page asks the rules, with JSON in and out as text, so both
/// sides read it the same way. `../rules.dart` hands these to the page; tests
/// call them on the Dart VM.
library;

import 'dart:convert';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'audience.dart';
import 'format.dart';
import 'json_text.dart';
import 'words.dart';

typedef _Json = Map<String, dynamic>;

List<_Json> _messages(String text) => (jsonDecode(text) as List).cast<_Json>();

/// Every field of a message, with its type and its words.
String fields() => jsonEncode(_field(messageFields, messageWords));

_Json _field(FieldType type, FieldWords words) => {
  'type': switch (type) {
    TextType() => 'text',
    ColorType() => 'color',
    DateType() => 'date',
    BoolType() => 'bool',
    NumberType() => 'number',
    WholeNumberType() => 'whole',
    ChoiceType() => 'choice',
    TextListType() => 'texts',
    FreeObjectType() => 'free',
    ObjectType() => 'object',
    ObjectListType() => 'objects',
  },
  'label': words.label,
  'hint': ?words.hint,
  'help': ?words.help,
  if (words.lines > 1) 'lines': words.lines,
  if (words.short) 'short': true,
  if (words.suggestions.isNotEmpty) 'suggestions': words.suggestions,
  if (type is ChoiceType)
    'choices': [
      for (final value in type.values) [value, words.choice(value)],
    ],
  if (_children(type) case final children?)
    'fields': {
      for (final MapEntry(key: name, value: child) in children.entries)
        name: _field(child, words.fields[name]!),
    },
};

Map<String, FieldType>? _children(FieldType type) => switch (type) {
  ObjectType(:final fields) => fields,
  ObjectListType(:final item) => item.fields,
  _ => null,
};

_Json _issue(Issue issue) => {
  ...issue.toJson(),
  'label': fieldLabel(issue.path),
};

/// The problems of one message, and why fields of one variant do nothing.
String inspect(String text, int variant) {
  final message = jsonDecode(text) as _Json;
  final path = ['variants', variant, 'content'];
  final content = getAt(message, path);
  final reasons = <String, String>{};
  void look(String inside, FieldType type) {
    if (whyNoEffect(inside, message, content) case final reason?) {
      reasons['${pathText(path)}.$inside'] = reason;
    }
    for (final MapEntry(key: name, value: child)
        in (_children(type) ?? const {}).entries) {
      look('$inside.$name', child);
    }
  }

  for (final MapEntry(key: name, value: type) in _children(
    fieldAt(path)!.$1,
  )!.entries) {
    look(name, type);
  }
  return jsonEncode({
    'issues': [for (final issue in checkMessage(message)) _issue(issue)],
    'reasons': reasons,
  });
}

String checkAll(String text) => jsonEncode([
  for (final issue in checkMessages(jsonDecode(text) as List)) _issue(issue),
]);

/// What published messages do for app users at [now], in milliseconds.
String statuses(String published, double now) {
  final time = DateTime.fromMillisecondsSinceEpoch(now.toInt());
  return jsonEncode([
    for (final message in _messages(published))
      messageStatus(message, time).name,
  ]);
}

String diff(String before, String after) {
  final diff = diffDocuments(jsonDecode(before), jsonDecode(after));
  _Json change(JsonChange change, String label) => {
    'label': label,
    'before': change.before,
    'after': change.after,
    'added': change.added,
    'removed': change.removed,
  };
  return jsonEncode({
    'added': diff.added,
    'removed': diff.removed,
    'changed': [
      for (final MapEntry(key: id, value: changes) in diff.changed.entries)
        {
          'id': id,
          'changes': [for (final c in changes) change(c, fieldLabel(c.path))],
        },
    ],
    'reordered': diff.reordered,
    'settings': [for (final c in diff.settings) change(c, c.path)],
    // Numbers such as 1e999 are endless, which JSON cannot hold.
  }, toEncodable: (value) => '$value');
}

bool equals(String a, String b) => jsonEquals(jsonDecode(a), jsonDecode(b));

double? readNumber(String text, bool whole) =>
    parseNumber(text, whole: whole)?.toDouble();

/// A date the way Dart reads it, or null.
String? readDate(String text) {
  final date = DateTime.tryParse(text);
  if (date == null) return null;
  return jsonEncode({
    'milliseconds': date.millisecondsSinceEpoch,
    'offset': formatOffset(date.toLocal().timeZoneOffset),
    'text': describeDate(text),
    'sentence': formatMessageDate(text),
  });
}

/// What messages ask for, to choose from instead of typing.
String known(String messages) {
  final all = _messages(messages);
  final known = KnownValues(all);
  return jsonEncode({
    'ids': {for (final raw in all) ?readMessage(raw)?.id}.toList(),
    'routes': [...known.routes],
    'events': [...known.events],
    'params': [...known.params],
    'paramTexts': [...known.paramTexts],
    'platforms': [...known.platforms],
    'envs': [...known.envs],
    'organizations': [...known.organizations],
    'roles': [...known.roles],
    'userIds': [...known.userIds],
    'attributes': [
      for (final MapEntry(key: name, value: values) in known.attributes.entries)
        [
          name,
          [...values],
        ],
    ],
  });
}

Future<String> audience(String text) async {
  final question = jsonDecode(text) as _Json;
  final happened = question['happened'] as _Json;
  final person = question['person'] as _Json;
  final answer = await checkAudience(
    messages: (question['messages'] as List).cast<_Json>(),
    happened: switch (happened['type']) {
      'on_route' => .route(happened['name'] as String),
      'on_event' => .event(
        happened['name'] as String,
        params: happened['params'] as _Json,
      ),
      _ => const .launch(),
    },
    person: IamUserContext(
      userId: person['userId'] as String,
      platform: person['platform'] as String,
      env: person['env'] as String,
      appVersion: person['appVersion'] as String,
      organizationId: person['organizationId'] as String?,
      roles: (person['roles'] as List).cast(),
      attributes: person['attributes'] as _Json,
    ),
    now: DateTime.fromMillisecondsSinceEpoch(question['now'] as int),
    history: {
      for (final MapEntry(key: id, value: state)
          in (question['history'] as _Json).entries)
        id: IamMessageState(
          impressions: state['impressions'] as int,
          dismissed: state['dismissed'] as bool,
        ),
    },
  );
  final variant = answer.variant;
  return jsonEncode({
    'messages': [
      for (final message in answer.messages)
        {
          'name': message.name,
          'title': message.title,
          'fits': message.fits,
          'shows': message.shows,
          'reasons': message.reasons,
        },
    ],
    'variant': variant == null
        ? null
        : {
            'index': variant.index,
            'total': variant.total,
            'title': variant.title,
            'delay': variant.delay.inMilliseconds,
          },
  });
}
