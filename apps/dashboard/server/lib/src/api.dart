import 'dart:io';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:shelf/shelf.dart';

import 'auth.dart';
import 'http.dart';
import 'json_exact.dart';
import 'remote_config/remote_config.dart';
import 'store.dart';

/// Same as in `pubspec.yaml`.
const serverVersion = '0.1.0';

const int _bodyLimit = 1024 * 1024;
const int _bodyLimitWithoutLogin = 16 * 1024;
const int _importLimit = 5 * 1024 * 1024;

/// `/api`, which only the dashboard uses.
class Api {
  Api({
    required this._store,
    required this._auth,
    required this._remoteConfig,
    this._publicUrl,
    this._trustProxy = false,
  });

  final Store _store;
  final Auth _auth;
  final RemoteConfigClient _remoteConfig;
  final Uri? _publicUrl;
  final bool _trustProxy;

  Future<Response> handle(Request request, List<String> path) async {
    Response response;
    try {
      response = await _answer(request, path);
    } on ApiError catch (error) {
      response = error.toResponse();
    }
    return response.change(headers: {'cache-control': 'no-store'});
  }

  Future<Response> _answer(Request request, List<String> path) async {
    final method = request.method == 'HEAD' ? 'GET' : request.method;
    if (method != 'GET') _checkOrigin(request);
    final token = _cookie(request);
    switch ((method, path)) {
      case ('GET', ['session']):
        return jsonResponse(_sessionJson(_auth.session(token)?.username));
      case ('POST', ['setup']):
        final body = await _body(request, limit: _bodyLimitWithoutLogin);
        final username = body.text('username');
        final value = await _auth.setUp(
          _address(request),
          body.text('token'),
          username,
          body.text('password'),
        );
        return _loggedIn(value);
      case ('POST', ['login']):
        final body = await _body(request, limit: _bodyLimitWithoutLogin);
        final value = await _auth.logIn(
          _address(request),
          body.text('username'),
          body.text('password'),
        );
        return _loggedIn(value);
    }
    final session = _auth.session(token);
    if (session == null) {
      throw const ApiError(401, 'login_required', 'Log in first.');
    }
    switch ((method, path)) {
      case ('POST', ['logout']):
        _auth.logOut(session);
        return _noContent(headers: {'set-cookie': _setCookie('', 0)});
      case ('POST', ['password']):
        final body = await _body(request);
        await _auth.changePassword(
          _address(request),
          session,
          body.text('current'),
          body.text('next'),
        );
        return _noContent();
      case ('GET', ['apps']):
        return jsonResponse(_store.apps());
      case ('POST', ['apps']):
        final body = await _body(request);
        final envs = body.list('envs');
        if (envs.isEmpty) {
          throw ApiError.field(
            'envs',
            'An app needs at least one environment.',
          );
        }
        return _created(
          _store.addApp(body.slug('slug'), body.name('name'), [
            for (final (i, env) in envs.indexed)
              if (env is Json)
                (
                  env.slug('slug', at: 'envs[$i].'),
                  env.name('name', at: 'envs[$i].'),
                )
              else
                throw const ApiError.badRequest(
                  'Each environment must be an object.',
                ),
          ]),
        );
      case ('PATCH', ['apps', final app]):
        final body = await _body(request);
        return jsonResponse(_store.renameApp(app, body.name('name')));
      case ('DELETE', ['apps', final app]):
        (await _body(request)).confirm(app);
        _store.deleteApp(app);
        return _noContent();
      case ('POST', ['apps', final app, 'envs']):
        final body = await _body(request);
        return _created(
          _store.addEnv(app, body.slug('slug'), body.name('name')),
        );
      case ('PATCH', ['apps', final app, 'envs', final env]):
        final body = await _body(request);
        return jsonResponse(
          _store.changeEnv(
            app,
            env,
            name: body.containsKey('name') ? body.name('name') : null,
            requireToken: body.containsKey('requireToken')
                ? body.value<bool>('requireToken')
                : null,
          ),
        );
      case ('DELETE', ['apps', final app, 'envs', final env]):
        (await _body(request)).confirm(env);
        _store.deleteEnv(app, env);
        return _noContent();
      case (_, ['apps', final app, 'envs', final env, 'remote-config', ...]):
        return await _remote(
          request,
          method,
          app,
          env,
          path.sublist(5),
          session,
        );
      case (_, ['apps', final app, 'envs', final env, ...final rest]):
        return await _environment(request, method, app, env, rest, session);
    }
    throw _unknownAddress;
  }

  /// Drafts, publishing and read tokens of one environment.
  Future<Response> _environment(
    Request request,
    String method,
    String app,
    String env,
    List<String> path,
    Session session,
  ) async {
    final query = request.url.queryParameters;
    switch ((method, path)) {
      case ('GET', ['draft']):
        return jsonResponse(_store.draft(app, env));
      case ('POST', ['draft', 'messages']):
        final body = parseWithProblems(await _text(request));
        _refuse(body);
        return _created(
          _store.addMessage(app, env, _object(body.value).value<Json>('json')),
        );
      case ('PUT', ['draft', 'messages', final id]):
        final body = parseWithProblems(await _text(request));
        final object = _object(body.value);
        final rev = object.value<int>('rev');
        // A list that was cut off can hide a problem nothing repairs.
        if (body.problems.length == maxProblems) _refuse(body);
        final json = restoreNumbers(
          parseExact(_store.message(app, env, id)),
          object.value<Json>('json'),
          body.problems,
          path: const ['json'],
        );
        _refuse(body);
        return jsonResponse(
          _store.changeMessage(app, env, id, rev, json! as Json),
        );
      case ('DELETE', ['draft', 'messages', final id]):
        _store.deleteMessage(app, env, id, query.number('rev'));
        return _noContent();
      case ('PUT', ['draft', 'order']):
        final body = await _body(request);
        final ids = body.list('ids');
        if (!ids.every((id) => id is String)) {
          throw const ApiError.badRequest('"ids" must be a list of texts.');
        }
        return jsonResponse(
          _store.orderMessages(
            app,
            env,
            body.value<int>('draftRev'),
            ids.cast<String>(),
          ),
        );
      case ('POST', ['draft', 'discard']):
        final body = await _body(request);
        return jsonResponse(
          _store.discardDraft(app, env, body.value<int>('draftRev')),
        );
      case ('POST', ['import']):
        final draftRev = query.number('draftRev');
        final append = switch (query['mode']) {
          'append' => true,
          'replace' => false,
          _ => throw const ApiError.badRequest(
            'Add mode=replace or mode=append to the address.',
          ),
        };
        final document = parseExact(await _text(request, limit: _importLimit));
        return jsonResponse(
          _store.importDraft(
            app,
            env,
            document,
            draftRev: draftRev,
            append: append,
          ),
        );
      case ('GET', ['export']):
        final (what, text) = switch (query) {
          {'number': _} => (
            'v${query.number('number')}',
            _store.export(app, env, number: query.number('number')),
          ),
          {'source': 'draft'} => (
            'draft',
            _store.export(app, env, draft: true),
          ),
          {'source': 'published'} => ('published', _store.export(app, env)),
          _ => throw const ApiError.badRequest(
            'Add source=draft, source=published or number=N to the address.',
          ),
        };
        return Response.ok(
          text,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'content-disposition':
                'attachment; filename="$app-$env-$what.json"',
          },
        );
      case ('POST', ['publish']):
        final body = await _body(request);
        return _created(
          _store.publish(
            app,
            env,
            draftRev: body.value<int>('draftRev'),
            publishedNumber: body.value<int?>('publishedNumber'),
            note: body.note('note'),
            by: session.username,
          ),
        );
      case ('GET', ['versions']):
        return jsonResponse(_store.versions(app, env));
      case ('GET', ['versions', final number]):
        return jsonResponse(_store.version(app, env, _pathNumber(number)));
      case ('POST', ['versions', final number, 'rollback']):
        final body = await _body(request);
        return _created(
          _store.rollBack(
            app,
            env,
            _pathNumber(number),
            publishedNumber: body.value<int>('publishedNumber'),
            by: session.username,
          ),
        );
      case ('POST', ['versions', final number, 'to-draft']):
        final body = await _body(request);
        return jsonResponse(
          _store.copyToDraft(
            app,
            env,
            _pathNumber(number),
            body.value<int>('draftRev'),
          ),
        );
      case ('GET', ['tokens']):
        return jsonResponse(_store.tokens(app, env));
      case ('POST', ['tokens']):
        final body = await _body(request);
        return _created(_store.addToken(app, env, body.name('name')));
      case ('DELETE', ['tokens', final id]):
        _store.deleteToken(app, env, _pathNumber(id));
        return _noContent();
    }
    throw _unknownAddress;
  }

  Future<Response> _remote(
    Request request,
    String method,
    String app,
    String env,
    List<String> path,
    Session session,
  ) async {
    Json state() => {
      'keys': [for (final key in _remoteConfig.listKeys()) key.toJson()],
      ..._store.remoteConfig(app, env),
    };
    try {
      switch ((method, path)) {
        case ('GET', []):
          return jsonResponse(state());
        case ('PUT', []):
          final body = await _body(request);
          final key = body.text('key');
          final parameter = body.text('parameter');
          if (!_remoteConfig.listKeys().any((found) => found.name == key)) {
            throw ApiError.field('key', 'There is no key file with this name.');
          }
          if (!RegExp(r'^[A-Za-z_]\w{0,255}$').hasMatch(parameter)) {
            throw ApiError.field(
              'parameter',
              'A parameter name has up to 256 letters, digits and underscores, '
                  'and does not start with a digit.',
            );
          }
          _store.setRemoteConfig(app, env, key, parameter);
          return jsonResponse(state());
        case ('DELETE', []):
          _store.deleteRemoteConfig(app, env);
          return _noContent();
        case ('POST', ['preview']):
          final body = await _body(request);
          final source = _store.pushSource(app, env, body.value<int>('number'));
          final preview = await _remoteConfig.preview(
            keyName: source.key,
            parameter: source.parameter,
            value: source.value,
          );
          return jsonResponse({
            ...preview.toJson(),
            'key': source.key,
            'parameter': source.parameter,
          });
        case ('POST', ['push']):
          final body = await _body(request);
          final etag = body.text('etag');
          final previewed = (body.text('key'), body.text('parameter'));
          final source = _store.pushSource(app, env, body.value<int>('number'));
          // The etag covers the whole Firebase project, so it does not notice
          // that the settings now name another parameter.
          if (previewed != (source.key, source.parameter)) {
            throw const ApiError.stale();
          }
          final templateVersion = await _remoteConfig.push(
            keyName: source.key,
            parameter: source.parameter,
            value: source.value,
            etag: etag,
          );
          final pushedAt = _store.recordPush(source, by: session.username);
          return jsonResponse({
            'pushedAt': pushedAt,
            'templateVersion': templateVersion,
          });
      }
    } on RemoteConfigException catch (error) {
      throw switch (error.code) {
        'remote_changed' => ApiError(409, 'remote_changed', error.message),
        'too_large' => ApiError(413, 'too_large', error.message),
        _ => ApiError(502, 'remote_config', error.message),
      };
    }
    throw _unknownAddress;
  }

  static const _unknownAddress = ApiError.notFound(
    'This address does not exist.',
  );

  // Who is asking

  /// Only the dashboard's own pages can send this header, because a browser
  /// asks first and this server never says yes to another site.
  void _checkOrigin(Request request) {
    final origin = request.headers['origin'];
    final own = origin == null || _isOwnOrigin(origin, request.headers['host']);
    if (!own || request.headers['x-requested-with'] != 'iam-dashboard') {
      throw const ApiError(
        403,
        'wrong_origin',
        'This request did not come from the dashboard. If you opened the '
            'dashboard at this address, check IAM_PUBLIC_URL on the server.',
      );
    }
  }

  bool _isOwnOrigin(String origin, String? host) {
    final url = Uri.tryParse(origin);
    if (url == null || url.host.isEmpty) return false;
    final own = _publicUrl;
    if (own != null) return '${url.scheme}://${url.authority}' == own.origin;
    return url.authority == host?.toLowerCase();
  }

  String _address(Request request) {
    final forwarded = request.headers['x-forwarded-for'];
    if (_trustProxy && forwarded != null) {
      final key = addressKey(forwarded.split(',').last.trim());
      if (key != null) return key;
    }
    final connection = request.context['shelf.io.connection_info'];
    final address = (connection as HttpConnectionInfo?)?.remoteAddress.address;
    return addressKey(address ?? '') ?? '';
  }

  bool get _isSecure => _publicUrl?.scheme == 'https';

  String get _cookieName => _isSecure ? '__Host-iam_session' : 'iam_session';

  String? _cookie(Request request) {
    for (final part in (request.headers['cookie'] ?? '').split(';')) {
      final equals = part.indexOf('=');
      if (equals < 0 || part.substring(0, equals).trim() != _cookieName) {
        continue;
      }
      return part.substring(equals + 1).trim();
    }
    return null;
  }

  String _setCookie(String value, int seconds) =>
      '$_cookieName=$value; Path=/; Max-Age=$seconds; HttpOnly; '
      'SameSite=Strict${_isSecure ? '; Secure' : ''}';

  Response _loggedIn(String cookie) => jsonResponse(
    _sessionJson(_auth.session(cookie)?.username),
    headers: {
      'set-cookie': _setCookie(
        cookie,
        Duration(days: _auth.sessionDays).inSeconds,
      ),
    },
  );

  Json _sessionJson(String? username) => {
    'setupRequired': _auth.setupRequired,
    'user': username == null ? null : {'username': username},
    'version': serverVersion,
  };
}

Response _created(Json body) => jsonResponse(body, status: 201);

Response _noContent({Map<String, String>? headers}) =>
    Response(204, headers: headers);

Future<String> _text(Request request, {int limit = _bodyLimit}) =>
    readBody(request, limit: limit);

Future<Json> _body(Request request, {int limit = _bodyLimit}) async =>
    _object(parseExact(await _text(request, limit: limit)));

Json _object(Object? body) => body is Json
    ? body
    : throw const ApiError.badRequest('The request must be a JSON object.');

/// Shows places as seen from the message, not from the request around it.
void _refuse(ExactJson body) {
  if (body.problems.isEmpty) return;
  throw inexactError([
    for (final issue in body.problems.values)
      Issue(
        issue.level,
        issue.code,
        issue.path.replaceFirst('json.', ''),
        issue.message,
      ),
  ]);
}

int _pathNumber(String text) =>
    int.tryParse(text) ??
    (throw const ApiError.notFound('This address does not exist.'));

extension on Map<String, String> {
  int number(String name) =>
      int.tryParse(this[name] ?? '') ??
      (throw ApiError.badRequest('Add $name=N to the address.'));
}

/// Reads fields of a request. Wrong types are mistakes in the caller's
/// program (400); wrong values can be fixed by the person (422).
extension on Json {
  T value<T>(String name) {
    final value = this[name];
    if (value is T && (value != null || containsKey(name))) return value;
    throw ApiError.badRequest('"$name" is missing or has the wrong type.');
  }

  String text(String name) => value<String>(name);

  List<Object?> list(String name) => value<List<Object?>>(name);

  String slug(String name, {String at = ''}) {
    final slug = text(name);
    if (RegExp(r'^[a-z0-9][a-z0-9-]{0,62}$').hasMatch(slug)) return slug;
    throw ApiError.field(
      '$at$name',
      'A short name has up to 63 lowercase letters, digits and dashes, and '
          'does not start with a dash.',
    );
  }

  String name(String name, {String at = ''}) {
    final text = this.text(name).trim();
    if (text.isNotEmpty && text.length <= 100) return text;
    throw ApiError.field('$at$name', 'A name needs 1 to 100 characters.');
  }

  String note(String name) {
    final text = this.text(name).trim();
    if (text.length <= 1000) return text;
    throw ApiError.field(name, 'A note can have up to 1000 characters.');
  }

  void confirm(String slug) {
    if (text('confirm') == slug) return;
    throw ApiError.field('confirm', 'Type "$slug" to delete it.');
  }
}
