import 'package:shelf/shelf.dart';

import 'http.dart';
import 'store.dart';

/// `/v1/{app}/{env}/messages.json`, the only address apps use.
class ReadAddress {
  ReadAddress(this._store);

  final Store _store;

  Response handle(Request request, List<String> path) {
    Response response;
    try {
      response = _answer(request, path);
    } on ApiError catch (error) {
      response = error.toResponse();
    }
    return response.change(
      headers: {
        'access-control-allow-origin': '*',
        'access-control-expose-headers': 'ETag',
      },
    );
  }

  Response _answer(Request request, List<String> path) {
    if (path case [final app, final env, 'messages.json']) {
      switch (request.method) {
        case 'GET' || 'HEAD':
          return _read(request, _store.published(app, env));
        case 'OPTIONS':
          return Response(
            204,
            headers: {
              'access-control-allow-methods': 'GET, HEAD',
              'access-control-allow-headers': 'Authorization, If-None-Match',
              'access-control-max-age': '86400',
            },
          );
      }
    }
    throw const ApiError.notFound('This address does not exist.');
  }

  Response _read(Request request, PublishedCopy copy) {
    final tokens = copy.tokenHashes;
    if (tokens != null && !_hasToken(request, tokens)) {
      return const ApiError(
        401,
        'login_required',
        'This address needs a valid read token.',
      ).toResponse().change(headers: {'www-authenticate': 'Bearer'});
    }
    final headers = {
      'etag': copy.etag,
      'cache-control': tokens == null
          ? 'public, no-cache'
          : 'private, no-cache',
    };
    if (etagMatches(request.headers['if-none-match'], copy.etag)) {
      return Response.notModified(headers: headers);
    }
    return Response.ok(
      copy.bytes,
      headers: {'content-type': 'application/json; charset=utf-8', ...headers},
    );
  }

  static bool _hasToken(Request request, Set<String> hashes) {
    final token = RegExp(
      r'^Bearer +(\S+)$',
      caseSensitive: false,
    ).firstMatch(request.headers['authorization'] ?? '')?[1];
    // Looking up a hash gives away nothing about the token, so this needs no
    // constant-time comparison.
    return token != null && hashes.contains(sha256Hex(token));
  }
}
