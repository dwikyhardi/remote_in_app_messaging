import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

/// The dashboard server in memory, as `docs/api.md` describes it.
class FakeServer {
  FakeServer({this.user = 'sam', this.setupRequired = false});

  /// One app `shop` with an empty environment `production`.
  factory FakeServer.withShop() =>
      FakeServer()..addApp('shop', 'Shop', {'production': 'Production'});

  static const password = 'correct horse battery';
  static const setupToken = 'setup-123';

  bool setupRequired;

  /// Null when logged out.
  String? user;
  final apps = <FakeApp>[];

  /// `METHOD /path` of every request, oldest first.
  final log = <String>[];

  /// Refuses every request with this, as when the connection is gone.
  bool isOffline = false;

  /// Runs once before the next request that changes something, to play a
  /// second person.
  void Function()? beforeNextChange;

  late final http.Client client = MockClient(_answer);

  FakeEnv get production => apps.first.envs['production']!;

  void addApp(String slug, String name, Map<String, String> envs) => apps.add(
    FakeApp(slug, name, {
      for (final env in envs.entries) env.key: FakeEnv(env.value),
    }),
  );

  Future<http.Response> _answer(http.Request request) async {
    log.add('${request.method} ${request.url.path}');
    if (isOffline) throw http.ClientException('no connection');
    try {
      if (request.method != 'GET') {
        if (request.headers['X-Requested-With'] != 'iam-dashboard') {
          throw const _Refusal(403, 'wrong_origin', 'Wrong origin.');
        }
        final change = beforeNextChange;
        beforeNextChange = null;
        change?.call();
      }
      final answer = _route(request);
      return http.Response.bytes(
        utf8.encode(answer is String ? answer : jsonEncode(answer)),
        answer == null
            ? 204
            : request.method == 'POST'
            ? 201
            : 200,
      );
    } on _Refusal catch (refusal) {
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'error': {
              'code': refusal.code,
              'message': refusal.message,
              if (refusal.issues.isNotEmpty)
                'issues': [for (final i in refusal.issues) i.toJson()],
            },
          }),
        ),
        refusal.status,
      );
    }
  }

  Map<String, Object?> get _session => {
    'setupRequired': setupRequired,
    'user': user == null ? null : {'username': user},
    'version': '0.1.0',
  };

  Object? _route(http.Request request) {
    final method = request.method;
    final path = request.url.pathSegments.sublist(1);
    final query = request.url.queryParameters;
    final body = request.body.isEmpty ? null : jsonDecode(request.body);

    switch ((method, path)) {
      case ('GET', ['session']):
        return _session;
      case ('POST', ['setup']):
        if (body['token'] != setupToken) {
          throw const _Refusal(
            401,
            'wrong_setup_token',
            'This setup token is wrong.',
          );
        }
        setupRequired = false;
        user = body['username'] as String;
        return _session;
      case ('POST', ['login']):
        if (body['password'] != password) {
          throw const _Refusal(
            401,
            'wrong_credentials',
            'The user name or the password is wrong.',
          );
        }
        user = body['username'] as String;
        return _session;
    }
    if (user == null) {
      throw const _Refusal(401, 'login_required', 'Log in first.');
    }
    switch ((method, path)) {
      case ('POST', ['logout']):
        user = null;
        return null;
      case ('POST', ['password']):
        if (body['current'] != password) {
          throw const _Refusal(
            401,
            'wrong_credentials',
            'The current password is wrong.',
          );
        }
        return null;
      case ('GET', ['apps']):
        return [for (final app in apps) app.toJson()];
      case ('POST', ['apps']):
        if (apps.any((app) => app.slug == body['slug'])) {
          throw const _Refusal(409, 'taken', 'This short name is taken.');
        }
        addApp(body['slug'] as String, body['name'] as String, {
          for (final env in body['envs'] as List)
            env['slug'] as String: env['name'] as String,
        });
        return apps.last.toJson();
    }
    final app = apps.where((app) => app.slug == path[1]).firstOrNull;
    if (app == null) throw const _Refusal.notFound();
    switch ((method, path.sublist(2))) {
      case ('PATCH', []):
        app.name = body['name'] as String;
        return app.toJson();
      case ('DELETE', []):
        if (body['confirm'] != app.slug) throw const _Refusal.notFound();
        apps.remove(app);
        return null;
      case ('POST', ['envs']):
        app.envs[body['slug'] as String] = FakeEnv(body['name'] as String);
        return app.toJson();
    }
    final slug = path[3];
    final env = app.envs[slug];
    if (env == null) throw const _Refusal.notFound();
    switch ((method, path.sublist(4))) {
      case ('PATCH', []):
        env
          ..name = body['name'] as String? ?? env.name
          ..requireToken = body['requireToken'] as bool? ?? env.requireToken;
        return env.toJson(app.slug, slug);
      case ('DELETE', []):
        if (body['confirm'] != slug) throw const _Refusal.notFound();
        app.envs.remove(slug);
        return null;
      case (_, final rest):
        return env.route(method, rest, query, body, request.body, user!);
    }
  }
}

class FakeApp {
  FakeApp(this.slug, this.name, this.envs);

  final String slug;
  String name;
  final Map<String, FakeEnv> envs;

  Json toJson() => {
    'slug': slug,
    'name': name,
    'envs': [for (final env in envs.entries) env.value.toJson(slug, env.key)],
  };
}

class FakeEnv {
  FakeEnv(this.name);

  String name;
  bool requireToken = false;
  int draftRev = 1;
  Json? settings = {'version': 1};
  final messages = <FakeMessage>[];
  final versions = <FakeVersion>[];
  final tokens = <Json>[];

  /// Extra problems per message id, next to what the real checks find.
  final issues = <String, List<Issue>>{};

  Map<String, String> keys = {};
  Json? remoteSettings;
  Json? lastPush;

  /// What Firebase holds, and its version.
  String? remoteValue;
  int remoteEtag = 1;

  void add(Json json) => messages.add(FakeMessage(json, ++draftRev));

  FakeMessage find(String id) => messages.firstWhere((m) => m.id == id);

  Object get document {
    final all = [for (final message in messages) message.json];
    return settings == null ? all : {...settings!, 'messages': all};
  }

  /// Publishes the drafts as they are.
  FakeVersion publish({String note = '', String by = 'sam'}) =>
      _addVersion(document, note: note, by: by);

  FakeVersion _addVersion(
    Object document, {
    required String by,
    String note = '',
    int? source,
  }) {
    final version = FakeVersion(
      versions.length + 1,
      jsonDecode(jsonEncode(document)) as Object,
      note: note,
      by: by,
      source: source,
    );
    versions.add(version);
    return version;
  }

  Json toJson(String app, String slug) => {
    'slug': slug,
    'name': name,
    'requireToken': requireToken,
    'publishedNumber': versions.lastOrNull?.number,
    'messageCount': messages.length,
    'readPath': '/v1/$app/$slug/messages.json',
  };

  Json _draft() => {
    'draftRev': draftRev,
    'settings': settings,
    'messages': [for (final message in messages) _message(message)],
    'published': versions.isEmpty
        ? null
        : {
            'number': versions.last.number,
            'publishedAt': '2026-12-01T08:00:00Z',
            'document': versions.last.document,
          },
  };

  Json _message(FakeMessage message) => {
    'id': message.id,
    'rev': message.rev,
    'updatedAt': '2026-12-01T08:00:00Z',
    'json': message.json,
    'issues': [
      for (final issue in [
        ...checkMessage(message.json),
        ...?issues[message.id],
      ])
        issue.toJson(),
    ],
  };

  void _expect(Object? actual, Object? sent) {
    if (actual != sent) {
      throw const _Refusal(409, 'stale', 'Somebody changed this.');
    }
  }

  void _checkEntry(Object? json, Iterable<String> taken, String path) {
    final id = json is Json ? json['id'] : null;
    if (id == '.' || id == '..') {
      final text =
          'The id "$id" cannot be used, because web addresses leave it out. '
          'Choose another one.';
      throw _Refusal(422, 'invalid', text, [
        Issue(IssueLevel.error, 'unusable_id', '$path.id', text),
      ]);
    }
    if (id is String && id.isNotEmpty && !taken.contains(id)) return;
    throw _Refusal(422, 'invalid', 'This message cannot be stored.', [
      Issue(
        IssueLevel.error,
        id is String ? 'duplicate_id' : 'missing_id',
        '$path.id',
        id is String
            ? 'The id "$id" is already used.'
            : 'A message needs a text "id".',
      ),
    ]);
  }

  void _replace(Object document) {
    settings = document is Json ? ({...document}..remove('messages')) : null;
    messages.clear();
    _append(document);
  }

  void _append(Object document) {
    final list = (document is Json ? document['messages'] : document) as List;
    list.cast<Json>().forEach(add);
  }

  int _number(Object? number) {
    _expect(versions.lastOrNull?.number, number);
    return number! as int;
  }

  Object? route(
    String method,
    List<String> path,
    Map<String, String> query,
    dynamic body,
    String text,
    String user,
  ) {
    switch ((method, path)) {
      case ('GET', ['draft']):
        return _draft();
      case ('POST', ['draft', 'messages']):
        _checkEntry(body['json'], messages.map((m) => m.id), 'json');
        add(body['json'] as Json);
        return _message(messages.last);
      case ('PUT', ['draft', 'messages', final id]):
        final message = _existing(id);
        _expect(message.rev, body['rev']);
        _checkEntry(
          body['json'],
          messages.map((m) => m.id).where((other) => other != id),
          'json',
        );
        message
          ..json = body['json'] as Json
          ..rev = ++draftRev;
        return _message(message);
      case ('DELETE', ['draft', 'messages', final id]):
        final message = _existing(id);
        _expect('${message.rev}', query['rev']);
        messages.remove(message);
        draftRev++;
        return null;
      case ('PUT', ['draft', 'order']):
        _expect(draftRev, body['draftRev']);
        final ids = (body['ids'] as List).cast<String>();
        final ordered = [for (final id in ids) find(id)];
        messages
          ..clear()
          ..addAll(ordered);
        draftRev++;
        return _draft();
      case ('POST', ['draft', 'discard']):
        _expect(draftRev, body['draftRev']);
        _replace(versions.last.document);
        return _draft();
      case ('POST', ['import']):
        _expect('$draftRev', query['draftRev']);
        final document = jsonDecode(text) as Object;
        final append = query['mode'] == 'append';
        final list =
            (document is Json ? document['messages'] : document) as List;
        final taken = append ? {for (final m in messages) m.id} : <String>{};
        for (final (i, entry) in list.indexed) {
          _checkEntry(entry, taken, 'messages[$i]');
          taken.add(entry['id'] as String);
        }
        append ? _append(document) : _replace(document);
        return _draft();
      case ('GET', ['export']):
        return jsonEncode(
          query['source'] == 'draft' ? document : versions.last.document,
        );
      case ('POST', ['publish']):
        _expect(draftRev, body['draftRev']);
        _expect(versions.lastOrNull?.number, body['publishedNumber']);
        final errors = [
          for (final message in messages)
            for (final issue in checkMessage(message.json))
              if (issue.level == IssueLevel.error) issue,
        ];
        if (errors.isNotEmpty) {
          throw _Refusal(422, 'invalid', 'Fix the errors first.', errors);
        }
        return _version(publish(note: body['note'] as String, by: user));
      case ('GET', ['versions']):
        return [for (final version in versions.reversed) _version(version)];
      case ('GET', ['versions', final number]):
        final version = versions[int.parse(number) - 1];
        return {..._version(version), 'document': version.document};
      case ('POST', ['versions', final number, 'rollback']):
        _number(body['publishedNumber']);
        final source = versions[int.parse(number) - 1];
        return _version(
          _addVersion(source.document, by: user, source: source.number),
        );
      case ('POST', ['versions', final number, 'to-draft']):
        _expect(draftRev, body['draftRev']);
        _replace(versions[int.parse(number) - 1].document);
        return _draft();
      case ('GET', ['tokens']):
        return tokens;
      case ('POST', ['tokens']):
        tokens.add({
          'id': tokens.length + 1,
          'name': body['name'],
          'createdAt': '2026-12-01T08:00:00Z',
        });
        return {...tokens.last, 'token': 'iam_secret'};
      case ('DELETE', ['tokens', final id]):
        tokens.removeWhere((token) => '${token['id']}' == id);
        return null;
      case ('GET', ['remote-config']):
        return _remoteConfig();
      case ('PUT', ['remote-config']):
        remoteSettings = {'key': body['key'], 'parameter': body['parameter']};
        return _remoteConfig();
      case ('DELETE', ['remote-config']):
        remoteSettings = null;
        return null;
      case ('POST', ['remote-config', 'preview']):
        _number(body['number']);
        if (remoteSettings == null) throw const _Refusal.notFound();
        final after = jsonEncode(versions.last.document);
        return {
          ...remoteSettings!,
          'etag': 'etag-$remoteEtag',
          'parameterExists': remoteValue != null,
          'group': null,
          'before': remoteValue,
          'after': after,
          'conditions': ['beta testers'],
          'totalChars': after.length,
          'limitChars': 1000000,
        };
      case ('POST', ['remote-config', 'push']):
        final number = _number(body['number']);
        _expect(remoteSettings?['key'], body['key'] as String);
        _expect(remoteSettings?['parameter'], body['parameter'] as String);
        if (body['etag'] != 'etag-$remoteEtag') {
          throw const _Refusal(409, 'remote_changed', 'It changed.');
        }
        remoteEtag++;
        remoteValue = jsonEncode(versions.last.document);
        lastPush = {
          'number': number,
          'pushedAt': '2026-12-01T08:00:00Z',
          'pushedBy': user,
        };
        return {'pushedAt': '2026-12-01T08:00:00Z', 'templateVersion': '7'};
    }
    throw const _Refusal.notFound();
  }

  FakeMessage _existing(String id) =>
      messages.where((m) => m.id == id).firstOrNull ??
      (throw const _Refusal.notFound());

  Json _version(FakeVersion version) => {
    'number': version.number,
    'kind': version.source == null ? 'publish' : 'rollback',
    'sourceNumber': version.source,
    'note': version.note,
    'createdAt': '2026-12-01T08:00:00Z',
    'createdBy': version.by,
    'messageCount': version.messageCount,
    'current': version == versions.last,
  };

  Json _remoteConfig() => {
    'keys': [
      for (final key in keys.entries) {'name': key.key, 'projectId': key.value},
    ],
    'settings': remoteSettings,
    'lastPush': lastPush,
  };
}

class FakeMessage {
  FakeMessage(this.json, this.rev);

  Json json;
  int rev;

  String get id => json['id'] as String;
}

class FakeVersion {
  FakeVersion(
    this.number,
    this.document, {
    required this.note,
    required this.by,
    required this.source,
  });

  final int number;
  final Object document;
  final String note;
  final String by;
  final int? source;

  int get messageCount => switch (document) {
    final List<Object?> list => list.length,
    final map => ((map as Json)['messages'] as List).length,
  };
}

class _Refusal implements Exception {
  const _Refusal(
    this.status,
    this.code,
    this.message, [
    this.issues = const [],
  ]);

  const _Refusal.notFound() : this(404, 'not_found', 'This does not exist.');

  final int status;
  final String code;
  final String message;
  final List<Issue> issues;
}
