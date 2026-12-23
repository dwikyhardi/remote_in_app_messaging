import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

/// Fails unless the real package reads every message in [documentJson] and
/// keeps the value of every field it knows.
void expectPackageReads(String documentJson) {
  final problem = packageReadProblem(documentJson);
  if (problem != null) fail(problem);
}

/// The first reason why the package does not read [documentJson] whole.
String? packageReadProblem(String documentJson) {
  final Object? document;
  try {
    document = jsonDecode(documentJson);
  } on FormatException catch (e) {
    return 'The document is not JSON: ${e.message}';
  }
  final raw = document is Map ? document['messages'] : document;
  if (raw is! List) return 'The document has no list of messages.';

  final logged = <String>[];
  final parsed = InAppMessagesParser(
    logError: (error, [stack, context]) => logged.add('$context: $error'),
  ).parse(documentJson);
  if (logged.isNotEmpty) {
    return 'The package logged an error:\n${logged.join('\n')}';
  }
  if (parsed.length != raw.length) {
    return 'The package read ${parsed.length} of ${raw.length} messages.';
  }
  for (final (i, message) in parsed.indexed) {
    final problem = _lost(
      messageFields,
      raw[i],
      jsonDecode(jsonEncode(message)),
      'messages[$i]',
    );
    if (problem != null) return problem;
  }
  return null;
}

/// Whether the package skips [message] because it cannot read it.
bool packageSkips(Object? message) =>
    const InAppMessagesParser().parse(jsonEncode([message])).isEmpty;

String? _lost(FieldType type, Object? raw, Object? read, String path) {
  // The package treats null like a missing field and may fill in a default.
  if (raw == null) return null;
  switch (type) {
    case ObjectType(:final fields):
      if (raw is! Map || read is! Map) break;
      for (final MapEntry(key: name, value: fieldType) in fields.entries) {
        final problem = _lost(
          fieldType,
          raw[name],
          read[name],
          '$path.$name',
        );
        if (problem != null) return problem;
      }
      return null;
    case ObjectListType(:final item):
      if (raw is! List || read is! List || raw.length != read.length) break;
      for (final (i, rawItem) in raw.indexed) {
        final problem = _lost(item, rawItem, read[i], '$path[$i]');
        if (problem != null) return problem;
      }
      return null;
    case DateType():
      if (raw is String &&
          read is String &&
          DateTime.parse(raw).isAtSameMomentAs(DateTime.parse(read))) {
        return null;
      }
    case _:
      if (jsonEquals(raw, read)) return null;
  }
  return '$path is ${jsonEncode(raw)} in the document, but the package read '
      '${jsonEncode(read)}.';
}
