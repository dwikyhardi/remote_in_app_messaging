import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:shelf/shelf.dart';

/// A broken 5 MB file could have a problem on every line. Nobody reads more
/// than this, so nothing collects more either.
const maxProblems = 100;

/// A refusal the client may see, so [message] must be safe to show.
class ApiError implements Exception {
  const ApiError(
    this.status,
    this.code,
    this.message, {
    this.issues,
    this.retryAfter,
  });

  const ApiError.badRequest(String message) : this(400, 'bad_request', message);

  const ApiError.notFound(String message) : this(404, 'not_found', message);

  const ApiError.stale()
    : this(
        409,
        'stale',
        'Someone changed this in the meantime. Load it again and repeat your '
            'change.',
      );

  const ApiError.invalid(String message, Iterable<Issue> issues)
    : this(422, 'invalid', message, issues: issues);

  /// An `invalid` error about one field of the request.
  ApiError.field(String path, String message)
    : this.invalid(message, [
        Issue(IssueLevel.error, 'bad_value', path, message),
      ]);

  final int status;
  final String code;
  final String message;
  final Iterable<Issue>? issues;
  final Duration? retryAfter;

  Response toResponse() => jsonResponse(
    {
      'error': {
        'code': code,
        'message': message,
        if (issues != null)
          'issues': [
            for (final issue in issues!.take(maxProblems)) issue.toJson(),
          ],
      },
    },
    status: status,
    headers: {
      if (retryAfter != null) 'retry-after': '${retryAfter!.inSeconds + 1}',
    },
  );
}

Response jsonResponse(
  Object? body, {
  int status = 200,
  Map<String, String> headers = const {},
}) => Response(
  status,
  body: jsonEncode(body),
  headers: {'content-type': 'application/json; charset=utf-8', ...headers},
);

/// Whether an `If-None-Match` header names [etag].
bool etagMatches(String? header, String etag) =>
    header != null &&
    header
        .split(',')
        .map((tag) => tag.trim())
        .any((tag) => tag == '*' || tag == etag || tag == 'W/$etag');

/// Reads a request body, keeping no more than [limit] bytes in memory.
Future<String> readBody(Request request, {required int limit}) async {
  final bytes = BytesBuilder(copy: false);
  final size = await _receive(request, limit, bytes);
  if (size > limit) {
    throw ApiError(
      413,
      'too_large',
      'This is larger than the '
          '${limit < 1 << 20 ? '${limit >> 10} KB' : '${limit >> 20} MB'} '
          'limit.',
    );
  }
  try {
    return utf8.decode(bytes.takeBytes());
  } on FormatException {
    throw const ApiError.badRequest('The text is not valid UTF-8.');
  }
}

/// How much of a body that is too large is read and thrown away. Closing a
/// connection on unread data can reset it, and the client would then never see
/// the answer.
const int _maxReceived = 100 * 1024 * 1024;

/// Throws away what is left of a body.
Future<void> discardBody(Request request) async {
  try {
    await _receive(request, 0, null);
  } on ApiError {
    // Too slow or cut off: there is nobody left to answer.
    // ignore: avoid_catching_errors
  } on StateError {
    // It was read already. shelf has no other way to ask.
  }
}

Future<int> _receive(Request request, int limit, BytesBuilder? into) async {
  var size = 0;
  final clock = Stopwatch()..start();
  const tooSlow = ApiError.badRequest('The request took too long.');
  try {
    await for (final chunk in request.read().timeout(
      const Duration(seconds: 30),
      onTimeout: (sink) => sink
        ..addError(tooSlow)
        ..close(),
    )) {
      if (clock.elapsed > const Duration(minutes: 5)) throw tooSlow;
      size += chunk.length;
      if (size <= limit) into?.add(chunk);
      if (size > _maxReceived) break;
    }
  } on IOException {
    throw const ApiError.badRequest('The request ended too early.');
  }
  return size;
}
