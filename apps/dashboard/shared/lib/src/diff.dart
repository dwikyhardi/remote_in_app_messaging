/// One changed value. [before] or [after] is null when [added] or [removed].
class JsonChange {
  const JsonChange(
    this.path, {
    this.before,
    this.after,
    this.added = false,
    this.removed = false,
  });

  /// Such as `variants[0].content.title`.
  final String path;
  final Object? before;
  final Object? after;
  final bool added;
  final bool removed;
}

/// What publishing a document would change, matched by message id.
class MessagesDiff {
  const MessagesDiff({
    required this.added,
    required this.removed,
    required this.changed,
    required this.reordered,
    required this.settings,
  });

  final List<String> added;
  final List<String> removed;

  /// Message id to its changed values.
  final Map<String, List<JsonChange>> changed;

  /// The messages both documents share are in a different order. Order matters:
  /// the package shows the first message that fits.
  final bool reordered;

  /// Changes outside `messages`, such as `version` or unknown fields.
  final List<JsonChange> settings;

  bool get isEmpty =>
      added.isEmpty &&
      removed.isEmpty &&
      changed.isEmpty &&
      !reordered &&
      settings.isEmpty;
}

/// Deep equality on decoded JSON. Map key order does not count.
bool jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && jsonEquals(a[key], b[key]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        a.indexed.every((item) => jsonEquals(item.$2, b[item.$1]));
  }
  return a == b;
}

/// Every value that differs between [before] and [after].
List<JsonChange> diffJson(Object? before, Object? after) {
  final changes = <JsonChange>[];

  void compare(String path, Object? before, Object? after) {
    if (before is Map && after is Map) {
      for (final key in {...before.keys, ...after.keys}) {
        final keyPath = path.isEmpty ? '$key' : '$path.$key';
        if (!before.containsKey(key)) {
          changes.add(JsonChange(keyPath, after: after[key], added: true));
        } else if (!after.containsKey(key)) {
          changes.add(JsonChange(keyPath, before: before[key], removed: true));
        } else {
          compare(keyPath, before[key], after[key]);
        }
      }
    } else if (before is List && after is List) {
      for (var i = 0; i < before.length || i < after.length; i++) {
        final itemPath = '$path[$i]';
        if (i >= before.length) {
          changes.add(JsonChange(itemPath, after: after[i], added: true));
        } else if (i >= after.length) {
          changes.add(JsonChange(itemPath, before: before[i], removed: true));
        } else {
          compare(itemPath, before[i], after[i]);
        }
      }
    } else if (before != after) {
      changes.add(JsonChange(path, before: before, after: after));
    }
  }

  compare('', before, after);
  return changes;
}

/// What apps read before the first publish.
const Map<String, Object> _nothingPublished = {
  'version': 1,
  'messages': <Object?>[],
};

/// Compares two whole documents, each either `{"messages": [...]}`, a bare
/// list, or null for "nothing published yet".
MessagesDiff diffDocuments(Object? before, Object? after) {
  final oldMessages = _messagesById(before);
  final newMessages = _messagesById(after);
  final changed = <String, List<JsonChange>>{};
  for (final MapEntry(key: id, value: message) in oldMessages.entries) {
    if (!newMessages.containsKey(id)) continue;
    final changes = diffJson(message, newMessages[id]);
    if (changes.isNotEmpty) changed[id] = changes;
  }
  return MessagesDiff(
    added: [...newMessages.keys.where((id) => !oldMessages.containsKey(id))],
    removed: [...oldMessages.keys.where((id) => !newMessages.containsKey(id))],
    changed: changed,
    reordered: !jsonEquals(
      [...oldMessages.keys.where(newMessages.containsKey)],
      [...newMessages.keys.where(oldMessages.containsKey)],
    ),
    settings: diffJson(
      _settings(before, other: after),
      _settings(after, other: before),
    ),
  );
}

/// An entry without an id of its own is named after its place in the list.
Map<String, Object?> _messagesById(Object? document) {
  final messages = document is Map ? document['messages'] : document;
  final byId = <String, Object?>{};
  if (messages is! List) return byId;
  for (final (i, message) in messages.indexed) {
    final id = message is Map ? message['id'] : null;
    final known = id is String && !byId.containsKey(id);
    byId[known ? id : 'messages[$i]'] = message;
  }
  return byId;
}

/// Everything outside `messages`, or null for a bare list, which has no place
/// for settings.
Object? _settings(Object? document, {required Object? other}) {
  final real = document ?? (other is List ? other : _nothingPublished);
  return real is Map ? ({...real}..remove('messages')) : null;
}
