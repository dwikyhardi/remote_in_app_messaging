import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database.dart';
import 'http.dart';
import 'passwords.dart';

typedef Json = Map<String, dynamic>;

typedef PushSource = ({
  int envId,
  int number,
  String key,
  String parameter,
  String value,
});

/// What apps read before the first publish, and what a new draft holds.
const emptyDocument = '{"version":1,"messages":[]}';

/// Everything the read address needs to answer without the database.
class PublishedCopy {
  PublishedCopy(String document, this.etag, this.tokenHashes)
    : bytes = utf8.encode(document);

  final Uint8List bytes;
  final String etag;

  /// Null when anyone may read.
  final Set<String>? tokenHashes;
}

String sha256Hex(String text) => sha256.convert(utf8.encode(text)).toString();

/// Apps, environments, drafts, versions, read tokens and Remote Config
/// settings. Answers are the JSON shapes of `docs/api.md`.
class Store {
  Store(this._db, {this._now = DateTime.now});

  final Database _db;
  final DateTime Function() _now;

  // Every change empties it, so it is never older than the database.
  final _published = <(String, String), PublishedCopy>{};

  void checkHealth() => _db.select('SELECT count(*) FROM sqlite_schema');

  PublishedCopy published(String app, String env) =>
      _published[(app, env)] ??= _readPublished(_env(app, env));

  PublishedCopy _readPublished(Row env) {
    final current = _currentVersion(env);
    final document = current?['document'] as String? ?? emptyDocument;
    return PublishedCopy(
      document,
      current?['etag'] as String? ?? _etag(document),
      env['require_token'] == 0
          ? null
          : {
              for (final row in _db.select(
                'SELECT token_hash FROM tokens WHERE env_id = ?',
                [env['id']],
              ))
                row['token_hash'] as String,
            },
    );
  }

  // Apps and environments

  List<Json> apps() => [
    for (final app in _db.select('SELECT * FROM apps ORDER BY name, slug'))
      _appJson(app),
  ];

  Json addApp(String slug, String name, List<(String, String)> envs) =>
      _change(() {
        if (_db.select('SELECT 1 FROM apps WHERE slug = ?', [
          slug,
        ]).isNotEmpty) {
          throw _taken(slug);
        }
        _db.execute('INSERT INTO apps (slug, name) VALUES (?, ?)', [
          slug,
          name,
        ]);
        for (final (envSlug, envName) in envs) {
          _addEnv(slug, envSlug, envName);
        }
        return _appJson(_app(slug));
      });

  Json renameApp(String app, String name) => _change(() {
    _db.execute('UPDATE apps SET name = ? WHERE id = ?', [
      name,
      _app(app)['id'],
    ]);
    return _appJson(_app(app));
  });

  void deleteApp(String app) => _change(
    () => _db.execute('DELETE FROM apps WHERE id = ?', [_app(app)['id']]),
  );

  Json addEnv(String app, String slug, String name) =>
      _change(() => _addEnv(app, slug, name));

  Json _addEnv(String app, String slug, String name) {
    final appId = _app(app)['id'];
    if (_db.select('SELECT 1 FROM envs WHERE app_id = ? AND slug = ?', [
      appId,
      slug,
    ]).isNotEmpty) {
      throw _taken(slug);
    }
    _db.execute(
      'INSERT INTO envs (app_id, slug, name, settings, draft_rev) '
      'VALUES (?, ?, ?, ?, ?)',
      [
        appId,
        slug,
        name,
        emptyDocument,
        // Higher than any number of an environment that had this name before,
        // so a page that still shows the old one cannot change the new one.
        _now().millisecondsSinceEpoch,
      ],
    );
    return _envJson(app, _env(app, slug));
  }

  Json changeEnv(String app, String env, {String? name, bool? requireToken}) =>
      _change(() {
        final row = _env(app, env);
        _db.execute(
          'UPDATE envs SET name = ?, require_token = ? WHERE id = ?',
          [
            name ?? row['name'],
            requireToken == null
                ? row['require_token']
                : requireToken
                ? 1
                : 0,
            row['id'],
          ],
        );
        return _envJson(app, _env(app, env));
      });

  void deleteEnv(String app, String env) => _change(
    () => _db.execute('DELETE FROM envs WHERE id = ?', [_env(app, env)['id']]),
  );

  Row _app(String slug) =>
      _db.select('SELECT * FROM apps WHERE slug = ?', [slug]).firstOrNull ??
      (throw const ApiError.notFound('This app does not exist.'));

  Row _env(String app, String env) =>
      _db.select('$_envSql WHERE a.slug = ? AND e.slug = ?', [
        app,
        env,
      ]).firstOrNull ??
      (throw const ApiError.notFound('This environment does not exist.'));

  static const _envSql = '''
SELECT e.*,
  (SELECT max(number) FROM versions WHERE env_id = e.id) AS published_number,
  (SELECT count(*) FROM messages WHERE env_id = e.id) AS message_count
FROM envs e JOIN apps a ON a.id = e.app_id''';

  Json _appJson(Row app) => {
    'slug': app['slug'],
    'name': app['name'],
    'envs': [
      for (final env in _db.select('$_envSql WHERE a.id = ? ORDER BY e.id', [
        app['id'],
      ]))
        _envJson(app['slug'] as String, env),
    ],
  };

  Json _envJson(String app, Row env) => {
    'slug': env['slug'],
    'name': env['name'],
    'requireToken': env['require_token'] != 0,
    'publishedNumber': env['published_number'],
    'messageCount': env['message_count'],
    'readPath': '/v1/$app/${env['slug']}/messages.json',
  };

  // Drafts

  Json draft(String app, String env) {
    final row = _env(app, env);
    final settings = row['settings'] as String?;
    final current = _currentVersion(row);
    return {
      'draftRev': row['draft_rev'],
      'settings': settings == null
          ? null
          : ((jsonDecode(settings) as Json)..remove('messages')),
      'messages': [
        for (final message in _messages(row)) _messageJson(message),
      ],
      'published': current == null
          ? null
          : {
              'number': current['number'],
              'publishedAt': current['created_at'],
              'document': jsonDecode(current['document'] as String),
            },
    };
  }

  /// The text of one message, to repair what a browser rounded.
  String message(String app, String env, String id) =>
      _message(_env(app, env), id)['json'] as String;

  Json addMessage(String app, String env, Object? json) => _change(() {
    final row = _env(app, env);
    _refuse([?_entryProblem(json, _ids(row))]);
    final rev = _nextRev(row);
    _insertMessages(row, rev, [json]);
    return _messageJson(_message(row, (json! as Json)['id'] as String));
  });

  Json changeMessage(String app, String env, String id, int rev, Json json) =>
      _change(() {
        final row = _env(app, env);
        _expect(_message(row, id)['rev'], rev);
        _refuse([?_entryProblem(json, _ids(row)..remove(id))]);
        _db.execute(
          'UPDATE messages SET id = ?, rev = ?, updated_at = ?, json = ? '
          'WHERE env_id = ? AND id = ?',
          [
            json['id'],
            _nextRev(row),
            _timestamp(),
            jsonEncode(json),
            row['id'],
            id,
          ],
        );
        return _messageJson(_message(row, json['id'] as String));
      });

  void deleteMessage(String app, String env, String id, int rev) => _change(() {
    final row = _env(app, env);
    _expect(_message(row, id)['rev'], rev);
    _db.execute('DELETE FROM messages WHERE env_id = ? AND id = ?', [
      row['id'],
      id,
    ]);
    _nextRev(row);
  });

  Json orderMessages(String app, String env, int draftRev, List<String> ids) =>
      _change(() {
        final row = _env(app, env);
        _expect(row['draft_rev'], draftRev);
        final known = _ids(row);
        if (ids.length != known.length ||
            !known.containsAll(ids.toSet()) ||
            ids.toSet().length != ids.length) {
          throw ApiError.field(
            'ids',
            'The new order must name every message exactly once.',
          );
        }
        for (final (position, id) in ids.indexed) {
          _db.execute(
            'UPDATE messages SET position = ? WHERE env_id = ? AND id = ?',
            [position, row['id'], id],
          );
        }
        _nextRev(row);
        return draft(app, env);
      });

  Json discardDraft(String app, String env, int draftRev) => _change(() {
    final row = _env(app, env);
    _expect(row['draft_rev'], draftRev);
    final current =
        _currentVersion(row) ??
        (throw const ApiError.notFound(
          'Nothing is published yet, so there is nothing to go back to.',
        ));
    _replaceDraft(row, jsonDecode(current['document'] as String));
    return draft(app, env);
  });

  Json copyToDraft(String app, String env, int number, int draftRev) =>
      _change(() {
        final row = _env(app, env);
        _expect(row['draft_rev'], draftRev);
        _replaceDraft(
          row,
          jsonDecode(_version(row, number)['document'] as String),
        );
        return draft(app, env);
      });

  Json importDraft(
    String app,
    String env,
    Object? document, {
    required int draftRev,
    required bool append,
  }) => _change(() {
    final row = _env(app, env);
    _expect(row['draft_rev'], draftRev);
    final entries = document is Json ? document['messages'] : document;
    if (entries is! List) {
      throw ApiError.field(
        'messages',
        'This file has no "messages" list, so it is not a messages file.',
      );
    }
    final taken = append ? _ids(row) : <String>{};
    _refuse([
      ...entries.indexed
          .map((e) => _entryProblem(e.$2, taken, path: 'messages[${e.$1}]'))
          .nonNulls
          .take(maxProblems),
    ]);
    if (append) {
      _insertMessages(row, _nextRev(row), entries);
    } else {
      _replaceDraft(row, document);
    }
    return draft(app, env);
  });

  void _replaceDraft(Row env, Object? document) {
    _db
      ..execute('DELETE FROM messages WHERE env_id = ?', [env['id']])
      ..execute('UPDATE envs SET settings = ? WHERE id = ?', [
        document is Json ? jsonEncode({...document, 'messages': []}) : null,
        env['id'],
      ]);
    _insertMessages(
      env,
      _nextRev(env),
      (document is Json ? document['messages'] : document) as List,
    );
  }

  void _insertMessages(Row env, int rev, List<Object?> entries) {
    final first =
        _db.select(
              'SELECT coalesce(max(position) + 1, 0) AS next FROM messages '
              'WHERE env_id = ?',
              [env['id']],
            ).first['next']
            as int;
    final insert = _db.prepare(
      'INSERT INTO messages (env_id, id, position, rev, updated_at, json) '
      'VALUES (?, ?, ?, ?, ?, ?)',
    );
    try {
      for (final (i, entry) in entries.cast<Json>().indexed) {
        insert.execute([
          env['id'],
          entry['id'],
          first + i,
          rev,
          _timestamp(),
          jsonEncode(entry),
        ]);
      }
    } finally {
      insert.close();
    }
  }

  /// A draft may hold mistakes, but each entry needs an id of its own. Adds
  /// the id to [taken].
  static Issue? _entryProblem(
    Object? entry,
    Set<String> taken, {
    String path = '',
  }) {
    Issue issue(String code, String path, String message) =>
        Issue(IssueLevel.error, code, path, message);
    if (entry is! Json) {
      return issue(
        'not_an_object',
        path,
        'A message must be an object in { }.',
      );
    }
    final idPath = path.isEmpty ? 'id' : '$path.id';
    final id = entry['id'];
    if (id is! String || id.isEmpty) {
      return issue('missing_id', idPath, 'A message needs a text "id".');
    }
    if (id == '.' || id == '..') {
      return issue(
        'unusable_id',
        idPath,
        'The id "$id" cannot be used, because web addresses leave it out. '
            'Choose another one.',
      );
    }
    if (utf8.decode(utf8.encode(id)) != id) {
      return issue('broken_id', idPath, 'This id holds a broken character.');
    }
    if (!taken.add(id)) {
      return issue('duplicate_id', idPath, 'The id "$id" is already used.');
    }
    return null;
  }

  static void _refuse(List<Issue> issues) {
    if (issues.isEmpty) return;
    throw ApiError.invalid(issues.first.message, issues);
  }

  List<Row> _messages(Row env) => _db.select(
    'SELECT * FROM messages WHERE env_id = ? ORDER BY position',
    [env['id']],
  );

  Row _message(Row env, String id) =>
      _db.select('SELECT * FROM messages WHERE env_id = ? AND id = ?', [
        env['id'],
        id,
      ]).firstOrNull ??
      (throw const ApiError.notFound('This message does not exist.'));

  Set<String> _ids(Row env) => {
    for (final row in _db.select('SELECT id FROM messages WHERE env_id = ?', [
      env['id'],
    ]))
      row['id'] as String,
  };

  Json _messageJson(Row message) {
    final json = jsonDecode(message['json'] as String) as Json;
    return {
      'id': message['id'],
      'rev': message['rev'],
      'updatedAt': message['updated_at'],
      'json': json,
      'issues': [for (final issue in checkMessage(json)) issue.toJson()],
    };
  }

  int _nextRev(Row env) =>
      _db.select(
            'UPDATE envs SET draft_rev = draft_rev + 1 WHERE id = ? '
            'RETURNING draft_rev',
            [env['id']],
          ).first['draft_rev']
          as int;

  Object? _draftDocument(Row env) {
    final messages = [
      for (final message in _messages(env))
        jsonDecode(message['json'] as String),
    ];
    final settings = env['settings'] as String?;
    if (settings == null) return messages;
    return (jsonDecode(settings) as Json)..['messages'] = messages;
  }

  // Publishing

  Json publish(
    String app,
    String env, {
    required int draftRev,
    required int? publishedNumber,
    required String note,
    required String by,
  }) => _change(() {
    final row = _env(app, env);
    _expect(row['draft_rev'], draftRev);
    _expect(row['published_number'], publishedNumber);
    final document = _draftDocument(row);
    final messages =
        (document is Json ? document['messages'] : document) as List;
    final errors = checkMessages(
      messages,
    ).where((issue) => issue.level == IssueLevel.error).toList();
    if (errors.isNotEmpty) {
      throw ApiError.invalid(
        'Apps would skip a message like this, or refuse what it asks for. '
        'Fix the errors first.',
        errors,
      );
    }
    return _addVersion(
      row,
      'publish',
      jsonEncode(document),
      messageCount: messages.length,
      note: note,
      by: by,
    );
  });

  Json rollBack(
    String app,
    String env,
    int number, {
    required int publishedNumber,
    required String by,
  }) => _change(() {
    final row = _env(app, env);
    _expect(row['published_number'], publishedNumber);
    final old = _version(row, number);
    // The same checks as publishing: they may have become stricter since.
    final document = jsonDecode(old['document'] as String);
    final messages =
        (document is Json ? document['messages'] : document) as List;
    final errors = checkMessages(
      messages,
    ).where((issue) => issue.level == IssueLevel.error).toList();
    if (errors.isNotEmpty) {
      throw ApiError.invalid(_notAgain(number, messages, errors.first), errors);
    }
    return _addVersion(
      row,
      'rollback',
      old['document'] as String,
      messageCount: old['message_count'] as int,
      sourceNumber: number,
      note: '',
      by: by,
    );
  });

  /// Says what in version [number] stops it from going live again, and how to
  /// go on.
  static String _notAgain(int number, List<Object?> messages, Issue issue) {
    final where = RegExp(r'^messages\[(\d+)\]\.?(.*)$').firstMatch(issue.path);
    final message = where == null ? null : messages[int.parse(where[1]!)];
    final id = message is Map ? message['id'] : null;
    var value = message;
    for (final step in RegExp(r'\w+').allMatches(where?[2] ?? '')) {
      final key = step[0]!;
      value = value is List
          ? value.elementAtOrNull(int.tryParse(key) ?? -1)
          : value is Map
          ? value[key]
          : null;
    }
    final kind = issue.path.endsWith('.imageUrl')
        ? 'image'
        : issue.path.endsWith('.url')
        ? 'link'
        : null;
    final shown = value is String && value.length > 80
        ? '${value.substring(0, 80)}...'
        : value;
    final what = [
      if (id is String) 'Message "$id"',
      if (kind != null && shown is String) '$kind "$shown"' else issue.path,
    ].join(', ');
    return 'Version $number cannot be made live again. $what: '
        '${issue.message} Open version $number, choose Copy into drafts, fix '
        'it in the editor, and publish.';
  }

  Json _addVersion(
    Row env,
    String kind,
    String document, {
    required int messageCount,
    required String note,
    required String by,
    int? sourceNumber,
  }) {
    final current = _currentVersion(env);
    if (document == (current?['document'] ?? emptyDocument)) {
      throw const ApiError(
        409,
        'nothing_to_publish',
        'This is the same as what apps already get.',
      );
    }
    final number = (current?['number'] as int? ?? 0) + 1;
    _db.execute(
      'INSERT INTO versions (env_id, number, kind, source_number, note, '
      'created_at, created_by, message_count, etag, document) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        env['id'],
        number,
        kind,
        sourceNumber,
        note,
        _timestamp(),
        by,
        messageCount,
        _etag(document),
        document,
      ],
    );
    return _versionJson(_version(env, number), number);
  }

  List<Json> versions(String app, String env) {
    final row = _env(app, env);
    return [
      for (final version in _db.select(
        'SELECT number, kind, source_number, note, created_at, created_by, '
        'message_count FROM versions WHERE env_id = ? ORDER BY number DESC',
        [row['id']],
      ))
        _versionJson(version, row['published_number'] as int?),
    ];
  }

  Json version(String app, String env, int number) {
    final row = _env(app, env);
    final version = _version(row, number);
    return {
      ..._versionJson(version, row['published_number'] as int?),
      'document': jsonDecode(version['document'] as String),
    };
  }

  /// The draft, or version [number], or the current version, as a file.
  String export(String app, String env, {int? number, bool draft = false}) {
    final row = _env(app, env);
    final document = draft
        ? _draftDocument(row)
        : jsonDecode(
            (number == null
                        ? _currentVersion(row)
                        : _version(row, number))?['document']
                    as String? ??
                (throw const ApiError.notFound('Nothing is published yet.')),
          );
    return '${const JsonEncoder.withIndent('  ').convert(document)}\n';
  }

  Row? _currentVersion(Row env) => _db.select(
    'SELECT * FROM versions WHERE env_id = ? ORDER BY number DESC LIMIT 1',
    [env['id']],
  ).firstOrNull;

  Row _version(Row env, int number) =>
      _db.select('SELECT * FROM versions WHERE env_id = ? AND number = ?', [
        env['id'],
        number,
      ]).firstOrNull ??
      (throw const ApiError.notFound('This version does not exist.'));

  Json _versionJson(Row version, int? currentNumber) => {
    'number': version['number'],
    'kind': version['kind'],
    'sourceNumber': version['source_number'],
    'note': version['note'],
    'createdAt': version['created_at'],
    'createdBy': version['created_by'],
    'messageCount': version['message_count'],
    'current': version['number'] == currentNumber,
  };

  static String _etag(String document) => '"${sha256Hex(document)}"';

  // Read tokens

  List<Json> tokens(String app, String env) => [
    for (final row in _db.select(
      'SELECT id, name, created_at FROM tokens WHERE env_id = ? ORDER BY id',
      [_env(app, env)['id']],
    ))
      _tokenJson(row),
  ];

  Json addToken(String app, String env, String name) => _change(() {
    final secret = base64Url.encode(randomBytes(32)).replaceAll('=', '');
    final token = 'iam_$secret';
    final row = _db.select(
      'INSERT INTO tokens (env_id, name, created_at, token_hash) '
      'VALUES (?, ?, ?, ?) RETURNING id, name, created_at',
      [_env(app, env)['id'], name, _timestamp(), sha256Hex(token)],
    ).first;
    return {..._tokenJson(row), 'token': token};
  });

  void deleteToken(String app, String env, int id) => _change(() {
    _db.execute('DELETE FROM tokens WHERE env_id = ? AND id = ?', [
      _env(app, env)['id'],
      id,
    ]);
    if (_db.updatedRows == 0) {
      throw const ApiError.notFound('This token does not exist.');
    }
  });

  Json _tokenJson(Row row) => {
    'id': row['id'],
    'name': row['name'],
    'createdAt': row['created_at'],
  };

  // Firebase Remote Config

  Json remoteConfig(String app, String env) {
    final row = _remoteConfig(_env(app, env));
    return {
      'settings': row == null
          ? null
          : {'key': row['key'], 'parameter': row['parameter']},
      'lastPush': row?['pushed_number'] == null
          ? null
          : {
              'number': row!['pushed_number'],
              'pushedAt': row['pushed_at'],
              'pushedBy': row['pushed_by'],
            },
    };
  }

  /// Forgets the last push when the target changes: it went somewhere else.
  void setRemoteConfig(String app, String env, String key, String parameter) =>
      _change(() {
        final row = _env(app, env);
        final old = _remoteConfig(row);
        if (old?['key'] == key && old?['parameter'] == parameter) return;
        _db.execute(
          'INSERT OR REPLACE INTO remote_config (env_id, key, parameter) '
          'VALUES (?, ?, ?)',
          [row['id'], key, parameter],
        );
      });

  void deleteRemoteConfig(String app, String env) => _change(
    () => _db.execute('DELETE FROM remote_config WHERE env_id = ?', [
      _env(app, env)['id'],
    ]),
  );

  /// Where to push, and the published text, when [number] is still current.
  PushSource pushSource(
    String app,
    String env,
    int number,
  ) {
    final row = _env(app, env);
    final settings =
        _remoteConfig(row) ??
        (throw const ApiError.notFound(
          'Remote Config is not set up for this environment.',
        ));
    _expect(row['published_number'], number);
    return (
      envId: row['id'] as int,
      number: number,
      key: settings['key'] as String,
      parameter: settings['parameter'] as String,
      value: _currentVersion(row)!['document'] as String,
    );
  }

  /// Remembers a push that Google has saved. Does nothing when the settings
  /// were changed or deleted while Google was answering.
  String recordPush(PushSource source, {required String by}) => _change(() {
    final at = _timestamp();
    _db.execute(
      'UPDATE remote_config SET pushed_number = ?, pushed_at = ?, '
      'pushed_by = ? WHERE env_id = ? AND key = ? AND parameter = ?',
      [source.number, at, by, source.envId, source.key, source.parameter],
    );
    return at;
  });

  Row? _remoteConfig(Row env) => _db.select(
    'SELECT * FROM remote_config WHERE env_id = ?',
    [env['id']],
  ).firstOrNull;

  // Helpers

  T _change<T>(T Function() body) {
    final result = transaction(_db, body);
    _published.clear();
    return result;
  }

  static void _expect(Object? actual, Object? expected) {
    if (actual != expected) throw const ApiError.stale();
  }

  static ApiError _taken(String slug) => ApiError(
    409,
    'taken',
    'The short name "$slug" is already used. Choose another one.',
  );

  String _timestamp() => _now().toUtc().toIso8601String();
}
