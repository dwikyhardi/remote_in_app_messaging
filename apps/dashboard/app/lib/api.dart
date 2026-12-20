import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

/// Talks to the dashboard server. `docs/api.md` is the contract.
///
/// Messages stay raw maps, so fields the dashboard does not know survive.
typedef Json = Map<String, dynamic>;

/// A request that did not work. [toString] is a sentence for the user.
class ApiException implements Exception {
  const ApiException(this.code, this.message, {this.issues = const []});

  /// A code from the contract, or `offline` / `bad_answer`.
  final String code;
  final String message;
  final List<Issue> issues;

  @override
  String toString() => message;
}

class Session {
  Session.fromJson(Json json)
    : setupRequired = json['setupRequired'] as bool,
      username = (json['user'] as Json?)?['username'] as String?,
      version = json['version'] as String;

  Session.loggedOut(Session before)
    : setupRequired = false,
      username = null,
      version = before.version;

  final bool setupRequired;

  /// Null when nobody is logged in.
  final String? username;
  final String version;
}

class AppInfo {
  AppInfo.fromJson(Json json)
    : slug = json['slug'] as String,
      name = json['name'] as String,
      envs = _list(json['envs'], EnvInfo.fromJson);

  final String slug;
  final String name;
  final List<EnvInfo> envs;
}

class EnvInfo {
  EnvInfo.fromJson(Json json)
    : slug = json['slug'] as String,
      name = json['name'] as String,
      requireToken = json['requireToken'] as bool,
      publishedNumber = json['publishedNumber'] as int?,
      messageCount = json['messageCount'] as int,
      readPath = json['readPath'] as String;

  final String slug;
  final String name;
  final bool requireToken;
  final int? publishedNumber;
  final int messageCount;
  final String readPath;
}

class Draft {
  Draft.fromJson(Json json)
    : draftRev = json['draftRev'] as int,
      settings = json['settings'] as Json?,
      messages = _list(json['messages'], DraftMessage.fromJson),
      published = json['published'] == null
          ? null
          : Published.fromJson(json['published'] as Json);

  final int draftRev;

  /// Everything outside `messages`; null when the file is a bare list.
  final Json? settings;
  final List<DraftMessage> messages;
  final Published? published;

  /// The whole file the way publishing would write it.
  Object get document => _document([for (final m in messages) m.json]);

  /// The file after adding [more] at the end.
  Object documentWith(List<Object?> more) =>
      _document([for (final m in messages) m.json, ...more]);

  Object _document(List<Object?> all) =>
      settings == null ? all : {...settings!, 'messages': all};

  DraftMessage? find(String id) =>
      messages.where((m) => m.id == id).firstOrNull;
}

class DraftMessage {
  DraftMessage.fromJson(Json json)
    : id = json['id'] as String,
      rev = json['rev'] as int,
      json = json['json'] as Json,
      issues = _list(json['issues'], Issue.fromJson);

  final String id;
  final int rev;
  final Json json;
  final List<Issue> issues;
}

class Published {
  Published.fromJson(Json json)
    : number = json['number'] as int,
      publishedAt = DateTime.parse(json['publishedAt'] as String),
      document = json['document'] as Object;

  final int number;
  final DateTime publishedAt;

  /// Either `{"messages": [...]}` or a bare list.
  final Object document;
}

class Version {
  Version.fromJson(Json json)
    : number = json['number'] as int,
      isRollback = json['kind'] == 'rollback',
      sourceNumber = json['sourceNumber'] as int?,
      note = json['note'] as String,
      createdAt = DateTime.parse(json['createdAt'] as String),
      createdBy = json['createdBy'] as String,
      messageCount = json['messageCount'] as int,
      current = json['current'] as bool,
      document = json['document'];

  final int number;
  final bool isRollback;
  final int? sourceNumber;
  final String note;
  final DateTime createdAt;
  final String createdBy;
  final int messageCount;
  final bool current;

  /// Only there when one version was asked for.
  final Object? document;
}

class ReadToken {
  ReadToken.fromJson(Json json)
    : id = json['id'] as int,
      name = json['name'] as String,
      createdAt = DateTime.parse(json['createdAt'] as String),
      token = json['token'] as String?;

  final int id;
  final String name;
  final DateTime createdAt;

  /// The secret itself, only there right after it was made.
  final String? token;
}

class RemoteConfig {
  RemoteConfig.fromJson(Json json)
    : projects = {
        for (final key in json['keys'] as List)
          key['name'] as String: key['projectId'] as String,
      },
      key = (json['settings'] as Json?)?['key'] as String?,
      parameter = (json['settings'] as Json?)?['parameter'] as String?,
      lastPush = json['lastPush'] == null
          ? null
          : (
              number: json['lastPush']['number'] as int,
              at: DateTime.parse(json['lastPush']['pushedAt'] as String),
              by: json['lastPush']['pushedBy'] as String,
            );

  /// Key name to Firebase project id.
  final Map<String, String> projects;

  /// Null until Remote Config is set up.
  final String? key;
  final String? parameter;
  final ({int number, DateTime at, String by})? lastPush;
}

class RemotePreview {
  RemotePreview.fromJson(Json json)
    : etag = json['etag'] as String,
      key = json['key'] as String,
      parameter = json['parameter'] as String,
      parameterExists = json['parameterExists'] as bool,
      group = json['group'] as String?,
      before = json['before'] as String?,
      after = json['after'] as String,
      conditions = (json['conditions'] as List).cast<String>(),
      totalChars = json['totalChars'] as int,
      limitChars = json['limitChars'] as int;

  final String etag;

  /// The settings this preview was made with.
  final String key;
  final String parameter;
  final bool parameterExists;
  final String? group;
  final String? before;
  final String after;
  final List<String> conditions;
  final int totalChars;
  final int limitChars;
}

List<T> _list<T>(Object? json, T Function(Json) fromJson) => [
  for (final item in json! as List) fromJson(item as Json),
];

class Api {
  Api(this._client, this.base);

  final http.Client _client;

  /// Address of the dashboard itself.
  final Uri base;

  /// Called when the server says the login is gone.
  void Function()? onLoginRequired;

  Future<Session> session() async =>
      Session.fromJson(await _json('GET', ['session']));

  Future<Session> setup(String token, String username, String password) async =>
      Session.fromJson(
        await _json(
          'POST',
          ['setup'],
          body: {'token': token, 'username': username, 'password': password},
        ),
      );

  Future<Session> login(String username, String password) async =>
      Session.fromJson(
        await _json(
          'POST',
          ['login'],
          body: {'username': username, 'password': password},
        ),
      );

  Future<void> logout() => _send('POST', ['logout']);

  Future<void> changePassword(String current, String next) =>
      _send('POST', ['password'], body: {'current': current, 'next': next});

  Future<List<AppInfo>> apps() async =>
      _list(await _decoded('GET', ['apps']), AppInfo.fromJson);

  /// [envs] maps slug to name.
  Future<void> createApp(String slug, String name, Map<String, String> envs) =>
      _send(
        'POST',
        ['apps'],
        body: {
          'slug': slug,
          'name': name,
          'envs': [
            for (final env in envs.entries)
              {'slug': env.key, 'name': env.value},
          ],
        },
      );

  Future<void> renameApp(String app, String name) =>
      _send('PATCH', ['apps', app], body: {'name': name});

  Future<void> deleteApp(String app, String confirm) =>
      _send('DELETE', ['apps', app], body: {'confirm': confirm});

  Future<void> createEnv(String app, String slug, String name) =>
      _send('POST', ['apps', app, 'envs'], body: {'slug': slug, 'name': name});

  EnvApi env(String app, String env) => EnvApi._(this, app, env);

  Future<Json> _json(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Object? body,
    String? text,
  }) async {
    final json = await _decoded(
      method,
      path,
      query: query,
      body: body,
      text: text,
    );
    return json! as Json;
  }

  Future<Object?> _decoded(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Object? body,
    String? text,
  }) async {
    final answer = await _send(
      method,
      path,
      query: query,
      body: body,
      text: text,
    );
    try {
      return jsonDecode(answer);
    } on FormatException {
      throw const ApiException(
        'bad_answer',
        'The server sent an answer this page does not understand. '
            'Reload the page and try again.',
      );
    }
  }

  /// Sends [body] as JSON, or [text] untouched, and returns the answer's text.
  Future<String> _send(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Object? body,
    String? text,
  }) async {
    // Browsers drop these from an address, which would then mean another one.
    final lost = path.where((part) => part == '.' || part == '..').firstOrNull;
    if (lost != null) {
      throw ApiException(
        'invalid',
        'The id "$lost" does not work in web addresses, so this message '
            'cannot be changed here. Download the drafts under Settings, '
            'give it another id in the file, then import the file.',
      );
    }
    final request = http.Request(
      method,
      Uri(
        scheme: base.scheme,
        host: base.host,
        port: base.port,
        pathSegments: ['api', ...path],
        queryParameters: query,
      ),
    );
    request.headers['X-Requested-With'] = 'iam-dashboard';
    final content = text ?? (body == null ? null : jsonEncode(body));
    if (content != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(content);
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request));
    } on http.ClientException {
      throw const ApiException(
        'offline',
        'The server cannot be reached. Check your connection and try again.',
      );
    }
    final answer = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 400) return answer;

    final error = _error(response.statusCode, answer);
    if (error.code == 'login_required') onLoginRequired?.call();
    throw error;
  }

  static ApiException _error(int status, String answer) {
    try {
      final error = (jsonDecode(answer) as Json)['error'] as Json;
      return ApiException(
        error['code'] as String,
        error['message'] as String,
        issues: _list(error['issues'] ?? const <Object>[], Issue.fromJson),
      );
    } on Object {
      // Not from our server: for example an error page of a proxy before it.
      return ApiException(
        'bad_answer',
        'The server answered with an error ($status). Try again in a moment.',
      );
    }
  }
}

/// The requests for one environment.
class EnvApi {
  EnvApi._(this._api, String app, String env)
    : _path = ['apps', app, 'envs', env];

  final Api _api;
  final List<String> _path;

  Future<void> update({String? name, bool? requireToken}) => _api._send(
    'PATCH',
    _path,
    body: {'name': ?name, 'requireToken': ?requireToken},
  );

  Future<void> delete(String confirm) =>
      _api._send('DELETE', _path, body: {'confirm': confirm});

  Future<Draft> draft() async =>
      Draft.fromJson(await _api._json('GET', [..._path, 'draft']));

  Future<void> addMessage(Json message) => _api._send(
    'POST',
    [
      ..._path,
      'draft',
      'messages',
    ],
    body: {'json': message},
  );

  Future<void> saveMessage(String id, int rev, Json message) => _api._send(
    'PUT',
    [..._path, 'draft', 'messages', id],
    body: {'rev': rev, 'json': message},
  );

  Future<void> deleteMessage(String id, int rev) => _api._send(
    'DELETE',
    [..._path, 'draft', 'messages', id],
    query: {'rev': '$rev'},
  );

  Future<Draft> reorder(int draftRev, List<String> ids) async => Draft.fromJson(
    await _api._json(
      'PUT',
      [..._path, 'draft', 'order'],
      body: {'draftRev': draftRev, 'ids': ids},
    ),
  );

  Future<Draft> discardDraft(int draftRev) async => Draft.fromJson(
    await _api._json(
      'POST',
      [..._path, 'draft', 'discard'],
      body: {'draftRev': draftRev},
    ),
  );

  /// Sends [text] exactly as it is, because decoding could change numbers.
  Future<Draft> import(
    String text, {
    required bool replace,
    required int draftRev,
  }) async => Draft.fromJson(
    await _api._json(
      'POST',
      [..._path, 'import'],
      query: {
        'mode': replace ? 'replace' : 'append',
        'draftRev': '$draftRev',
      },
      text: text,
    ),
  );

  /// The file's text, untouched.
  Future<String> export({required bool published}) => _api._send(
    'GET',
    [..._path, 'export'],
    query: {'source': published ? 'published' : 'draft'},
  );

  Future<Version> publish({
    required int draftRev,
    required int? publishedNumber,
    required String note,
  }) async => Version.fromJson(
    await _api._json(
      'POST',
      [..._path, 'publish'],
      body: {
        'draftRev': draftRev,
        'publishedNumber': publishedNumber,
        'note': note,
      },
    ),
  );

  Future<List<Version>> versions() async => _list(
    await _api._decoded('GET', [..._path, 'versions']),
    Version.fromJson,
  );

  Future<Version> version(int number) async => Version.fromJson(
    await _api._json('GET', [..._path, 'versions', '$number']),
  );

  Future<Version> rollback(int number, int publishedNumber) async =>
      Version.fromJson(
        await _api._json(
          'POST',
          [..._path, 'versions', '$number', 'rollback'],
          body: {'publishedNumber': publishedNumber},
        ),
      );

  Future<Draft> copyToDraft(int number, int draftRev) async => Draft.fromJson(
    await _api._json(
      'POST',
      [..._path, 'versions', '$number', 'to-draft'],
      body: {'draftRev': draftRev},
    ),
  );

  Future<List<ReadToken>> tokens() async => _list(
    await _api._decoded('GET', [..._path, 'tokens']),
    ReadToken.fromJson,
  );

  Future<ReadToken> createToken(String name) async => ReadToken.fromJson(
    await _api._json('POST', [..._path, 'tokens'], body: {'name': name}),
  );

  Future<void> deleteToken(int id) =>
      _api._send('DELETE', [..._path, 'tokens', '$id']);

  Future<RemoteConfig> remoteConfig() async => RemoteConfig.fromJson(
    await _api._json('GET', [..._path, 'remote-config']),
  );

  Future<RemoteConfig> saveRemoteConfig(String key, String parameter) async =>
      RemoteConfig.fromJson(
        await _api._json(
          'PUT',
          [..._path, 'remote-config'],
          body: {'key': key, 'parameter': parameter},
        ),
      );

  Future<void> deleteRemoteConfig() =>
      _api._send('DELETE', [..._path, 'remote-config']);

  Future<RemotePreview> previewPush(int number) async => RemotePreview.fromJson(
    await _api._json(
      'POST',
      [..._path, 'remote-config', 'preview'],
      body: {'number': number},
    ),
  );

  /// Sends what [shown] showed, or nothing when that is out of date.
  Future<void> push(int number, RemotePreview shown) => _api._send(
    'POST',
    [
      ..._path,
      'remote-config',
      'push',
    ],
    body: {
      'number': number,
      'etag': shown.etag,
      'key': shown.key,
      'parameter': shown.parameter,
    },
  );
}
