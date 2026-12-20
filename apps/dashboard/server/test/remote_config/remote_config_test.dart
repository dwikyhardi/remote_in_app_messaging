import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:iam_dashboard_server/src/remote_config/remote_config.dart';
import 'package:iam_dashboard_server/src/remote_config/template.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _token = 'ya29.fake-access-token-for-tests-only';
const _oldValue = '{"version":1,"messages":[]}';
const _newValue = r'{"version":1,"messages":[{"id":"a","t":"\"é\\ 😀"}]}';

/// Odd spacing, escapes and numbers on purpose: all of it must survive.
final String _template =
    '''
{
  "conditions": [
    {"name": "ios", "expression": "device.os == 'ios'", "tagColor": "BLUE"},
    {"name": "beta \\u0026 \\"new\\"", "expression": "percent <= 10"}
  ],
  "futureField": {"big": 123456789012345678901234567890.10, "one": 1.0,
    "exp": 1E+2, "nothing": null, "list": [ 1, [ ], { } , "]}" ]},
  "parameters": {
    "zebra": {"defaultValue": {"useInAppDefault": true}},
    "iam": {
      "description": "Shown \\u003cin app\\u003e",
      "conditionalValues": {
        "ios": {"value": "own \\"value\\" }"},
        "beta \\u0026 \\"new\\"": {"rolloutValue":
          {"rolloutId": "rollout_1", "value": "r", "percent": 12.50}}
      },
      "defaultValue": { "value" : ${jsonEncode(_oldValue)} },
      "valueType": "JSON",
      "unknown": [0.10]
    },
    "alpha": {"defaultValue": {"value": "a"}, "valueType": "STRING"}
  },
  "parameterGroups": {
    "Z group": {"description": "d", "parameters": {
      "grouped": {"defaultValue": {"value": "before"}},
      "switch": {"defaultValue": {"value": "true"}, "valueType": "BOOLEAN"},
      "count": {"defaultValue": {"value": "1"}, "valueType": "NUMBER"}
    }},
    "A group": {"description": "empty"}
  },
  "version": {"versionNumber": "7", "isLegacy": true}
}
''';

/// Collects what would go to the log.
class _Lines implements Stdout {
  _Lines(this.lines);

  final List<String> lines;

  @override
  void writeln([Object? object = '']) => lines.add('$object');

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Handler = FutureOr<void> Function(HttpRequest request, String body);

/// The token endpoint and the Remote Config API in one local server.
class _FakeGoogle {
  late final HttpServer _server;
  String template = _template;
  int version = 7;

  /// Replaces the normal answer of `token`, `GET`, `validate` or `PUT`.
  final Map<String, _Handler> on = {};
  final List<({String step, HttpHeaders headers, String body, Uri uri})> seen =
      [];

  String get etag => 'etag-123-$version';
  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');
  List<String> get steps => [for (final request in seen) request.step];
  String get lastBody => seen.last.body;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) => unawaited(_handle(request)));
  }

  Future<void> stop() => _server.close(force: true);

  int get openConnections => _server.connectionsInfo().total;

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    final step = switch (request) {
      HttpRequest(uri: Uri(path: '/token')) => 'token',
      HttpRequest(
        uri: Uri(queryParameters: {'validateOnly': 'true'}),
        method: 'PUT',
      ) =>
        'validate',
      _ => request.method,
    };
    seen.add((
      step: step,
      headers: request.headers,
      body: body,
      uri: request.uri,
    ));
    await (on[step] ?? _answer)(request, body);
  }

  Future<void> _answer(HttpRequest request, String body) async {
    if (request.uri.path == '/token') {
      await reply(
        request,
        200,
        '{"access_token":"$_token","expires_in":3599,"token_type":"Bearer"}',
      );
      return;
    }
    expect(request.uri.path, '/v1/projects/demo-project/remoteConfig');
    expect(request.headers.value('authorization'), 'Bearer $_token');
    if (request.method == 'GET') {
      await reply(request, 200, template, tag: etag);
    } else if (request.headers.value('if-match') != etag) {
      await refuse(request, 412, 'FAILED_PRECONDITION', 'ETag mismatch');
    } else if (request.uri.hasQuery) {
      await reply(request, 200, body, tag: 'etag-123-0');
    } else {
      version++;
      template = body;
      final saved = '{"version":{"versionNumber":"$version"}}';
      await reply(request, 200, saved, tag: etag);
    }
  }

  Future<void> reply(
    HttpRequest request,
    int status,
    String body, {
    String? tag,
  }) async {
    final response = request.response..statusCode = status;
    response.headers.contentType = ContentType.json;
    if (tag != null) response.headers.set('etag', tag);
    if (request.headers.value('accept-encoding')?.contains('gzip') ?? false) {
      response.headers.set('content-encoding', 'gzip');
      response.add(gzip.encode(utf8.encode(body)));
    } else {
      response.headers.removeAll('etag');
      response.add(utf8.encode(body));
    }
    await response.close();
  }

  Future<void> refuse(
    HttpRequest request,
    int code,
    String status,
    String message,
  ) => reply(
    request,
    code,
    jsonEncode({
      'error': {'code': code, 'message': message, 'status': status},
    }),
  );
}

void main() {
  late String privateKey;
  late Directory temp;
  late Directory keys;
  late _FakeGoogle google;
  late RemoteConfigClient client;

  setUpAll(() {
    // Made fresh for each run, so no key is ever stored in the repository.
    final made = Process.runSync('openssl', [
      'genpkey',
      '-algorithm',
      'RSA',
      '-pkeyopt',
      'rsa_keygen_bits:2048',
    ]);
    privateKey = made.stdout as String;
    expect(privateKey, startsWith('-----BEGIN PRIVATE KEY-----'));
  });

  Map<String, dynamic> keyJson() => {
    'type': 'service_account',
    'project_id': 'demo-project',
    'private_key_id': 'abc',
    'private_key': privateKey,
    'client_email': 'dashboard@demo-project.iam.example.com',
    'client_id': '1',
    'token_uri': 'https://oauth2.googleapis.com/token',
  };

  File writeKey(String path, Object content) =>
      File(path)
        ..writeAsStringSync(content is String ? content : jsonEncode(content));

  RemoteConfigClient clientWith({Duration? timeout}) => RemoteConfigClient(
    keysDir: keys,
    apiBase: google.base,
    tokenUri: google.base.replace(path: '/token'),
    timeout: timeout ?? const Duration(seconds: 10),
  );

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('iam_remote_config');
    keys = Directory(p.join(temp.path, 'keys'))..createSync();
    writeKey(p.join(keys.path, 'demo.json'), keyJson());
    google = _FakeGoogle();
    await google.start();
    client = clientWith();
  });

  tearDown(() async {
    client.close();
    await google.stop();
    temp.deleteSync(recursive: true);
  });

  Future<RemoteConfigPreview> preview({
    String key = 'demo',
    String parameter = 'iam',
    String value = _newValue,
  }) => client.preview(keyName: key, parameter: parameter, value: value);

  Future<String> push({
    String parameter = 'iam',
    String value = _newValue,
    String? etag,
  }) => client.push(
    keyName: 'demo',
    parameter: parameter,
    value: value,
    etag: etag ?? google.etag,
  );

  /// Every failure in this file goes through here, so each one is also checked
  /// for pieces of the private key, the token and the login request.
  Future<RemoteConfigException> failure(
    Future<Object?> Function() action,
    String code,
  ) async {
    try {
      await action();
    } on RemoteConfigException catch (error) {
      final text = '$error ${error.message}';
      final secrets = [
        ...privateKey.split('\n').where((line) => line.length > 16),
        _token,
        for (final request in google.seen)
          if (request.step == 'token') request.body,
      ];
      for (final secret in secrets) {
        for (var i = 0; i + 16 <= secret.length; i += 16) {
          expect(text, isNot(contains(secret.substring(i, i + 16))));
        }
      }
      expect(error.code, code);
      return error;
    }
    fail('Expected a RemoteConfigException($code).');
  }

  String replaced(String from, String to) {
    expect(from.allMatches(_template), hasLength(1));
    return _template.replaceFirst(from, to);
  }

  group('changing the template', () {
    test('a top-level parameter changes and nothing else does', () async {
      final result = await preview();

      expect(google.steps, ['token', 'GET', 'validate']);
      expect(
        google.lastBody,
        replaced(jsonEncode(_oldValue), jsonEncode(_newValue)),
      );
      expect(result.toJson(), {
        'etag': 'etag-123-7',
        'parameterExists': true,
        'group': null,
        'before': _oldValue,
        'after': _newValue,
        'conditions': ['ios', 'beta & "new"'],
        'totalChars':
            _newValue.length +
            'own "value" }'.length +
            'r'.length +
            'a'.length +
            'before'.length +
            'true'.length +
            '1'.length,
        'limitChars': 1000000,
      });
      expect(google.template, _template, reason: 'A preview saves nothing.');
    });

    test('a parameter inside a group changes in place', () async {
      final result = await preview(parameter: 'grouped');

      expect(result.group, 'Z group');
      expect(result.before, 'before');
      expect(result.conditions, isEmpty);
      expect(
        google.lastBody,
        replaced('"before"', jsonEncode(_newValue)),
      );
    });

    test('a missing parameter is added at the top level as JSON', () async {
      final result = await preview(parameter: 'messages');

      expect(result.parameterExists, isFalse);
      expect(result.group, isNull);
      expect(result.before, isNull);
      final entry = jsonEncode({
        'defaultValue': {'value': _newValue},
        'valueType': 'JSON',
      });
      expect(
        google.lastBody,
        replaced(
          '"valueType": "STRING"}\n  }',
          '"valueType": "STRING"}\n  ,"messages":$entry}',
        ),
      );
    });

    for (final empty in ['{}', ' { "parameters" : { } } ']) {
      test('the first parameter of the project: $empty', () async {
        google.template = empty;
        await preview();
        expect(jsonDecode(google.lastBody), {
          'parameters': {
            'iam': {
              'defaultValue': {'value': _newValue},
              'valueType': 'JSON',
            },
          },
        });
      });
    }

    test(
      '"use in-app default" is replaced, not kept next to a value',
      () async {
        final result = await preview(parameter: 'zebra');
        expect(result.parameterExists, isTrue);
        expect(result.before, isNull);
        expect(
          google.lastBody,
          replaced(
            '{"useInAppDefault": true}',
            '{"value":${jsonEncode(_newValue)}}',
          ),
        );
      },
    );

    test('a parameter with only conditional values gets a default', () async {
      google.template =
          '{"parameters":{"iam":{"conditionalValues":{"x":{"value":"1"}}}}}';
      final result = await preview(value: '{}');
      expect(result.conditions, ['x']);
      expect(
        google.lastBody,
        '{"parameters":{"iam":{"conditionalValues":{"x":{"value":"1"}},'
        '"defaultValue":{"value":"{}"}}}}',
      );
    });

    test('a true/false or number parameter is refused', () async {
      for (final name in ['switch', 'count']) {
        final error = await failure(
          () => preview(parameter: name),
          'rejected',
        );
        expect(error.message, contains('"$name"'));
      }
      expect(google.steps, isNot(contains('validate')));
    });

    test('a running rollout, experiment or personalization is kept', () async {
      for (final kind in [
        'rolloutValue',
        'experimentValue',
        'personalizationValue',
      ]) {
        google.template =
            '{"parameters":{"iam":{"defaultValue":{"$kind":{"value":"x"}}}}}';
        await failure(preview, 'rejected');
        await failure(push, 'rejected');
      }
      expect(google.steps, isNot(contains('validate')));
      expect(google.steps, isNot(contains('PUT')));
    });

    test('a template it cannot read is left alone', () async {
      for (final garbage in [
        'not json',
        '',
        '[]',
        '{"parameters":[]}',
        '{"parameters":null}',
        '{"parameters":{"iam":"x"}}',
        '{"parameters":{"iam":{"defaultValue":{"value":5}}}}',
        '{"parameters":{"iam":{"conditionalValues":[]}}}',
        '{"parameterGroups":{"g":{"parameters":7}}}',
      ]) {
        google.template = garbage;
        await failure(preview, 'unreachable');
        await failure(push, 'unreachable');
      }
      expect(google.steps.toSet(), {'token', 'GET'});
    });
  });

  group('limits', () {
    test('too many characters in all values together', () async {
      final value = '"${'x' * maxTotalValueChars}"';
      final error = await failure(() => preview(value: value), 'too_large');
      final total = value.length + 'own "value" }rabeforetrue1'.length;
      expect(error.message, contains('$total'));
      expect(error.message, contains('1000000'));
      await failure(() => push(value: value), 'too_large');
      expect(google.steps.toSet(), {'token', 'GET'});
    });

    test('exactly the limit is allowed', () async {
      google.template = '{"parameters":{"b":{"defaultValue":{"value":"12"}}}}';
      final result = await preview(value: 'x' * (maxTotalValueChars - 2));
      expect(result.totalChars, result.limitChars);
      await failure(
        () => preview(value: 'x' * (maxTotalValueChars - 1)),
        'too_large',
      );
    });

    test('a new parameter name must fit and start correctly', () async {
      final error = await failure(
        () => preview(parameter: 'x' * 257),
        'too_large',
      );
      expect(error.message, allOf(contains('257'), contains('256')));
      for (final name in ['', '1a', ' a', 'é']) {
        await failure(() => preview(parameter: name), 'rejected');
      }
    });

    test('a full project can change a parameter but not add one', () async {
      google.template = jsonEncode({
        'parameters': {
          for (var i = 0; i < maxParameters; i++) 'p$i': <String, dynamic>{},
        },
      });
      final error = await failure(preview, 'too_large');
      expect(error.message, allOf(contains('3001'), contains('3000')));
      expect((await preview(parameter: 'p5')).parameterExists, isTrue);
    });

    test('an endless answer is not read to the end', () async {
      google.on['GET'] = (request, _) async {
        // A good template, followed by 40 MB of spaces once unpacked.
        final padded = [...utf8.encode('{}'), ...List.filled(40 << 20, 32)];
        final response = request.response
          ..headers.set('etag', google.etag)
          ..headers.set('content-encoding', 'gzip')
          ..add(gzip.encode(padded));
        await response.close().catchError((_) => null);
      };
      await failure(preview, 'unreachable');
    });
  });

  group('pushing', () {
    test('saves what the preview showed', () async {
      final shown = await preview();
      google.seen.clear();

      expect(await push(etag: shown.etag), '8');
      expect(google.steps, ['token', 'GET', 'PUT']);
      expect(google.seen.last.headers.value('if-match'), 'etag-123-7');
      expect(google.seen.last.uri.hasQuery, isFalse);
      expect(
        google.template,
        replaced(jsonEncode(_oldValue), jsonEncode(_newValue)),
      );
    });

    test('a change by someone else after the preview is kept', () async {
      final shown = await preview();
      final theirs = google.template = replaced('"a"', '"their change"');
      google
        ..version = 8
        ..seen.clear();

      await failure(() => push(etag: shown.etag), 'remote_changed');
      expect(google.steps, ['token', 'GET']);
      expect(google.template, theirs);
    });

    test('a change by someone else right before saving is kept', () async {
      google.on['GET'] = (request, _) async {
        final (text, tag) = (google.template, google.etag);
        google.version++;
        await google.reply(request, 200, text, tag: tag);
      };
      await failure(push, 'remote_changed');
      expect(google.steps, ['token', 'GET', 'PUT']);
      expect(google.template, _template);
    });

    test('every way Google reports a conflict', () async {
      for (final (code, status, message) in [
        (409, 'ABORTED', 'conflict'),
        (412, 'FAILED_PRECONDITION', ''),
        (400, 'FAILED_PRECONDITION', 'old'),
        (400, 'INVALID_ARGUMENT', '[VERSION_MISMATCH]: Expected 7, found 8'),
      ]) {
        google
          ..seen.clear()
          ..on['PUT'] = google.on['validate'] = (request, _) =>
              google.refuse(request, code, status, message);
        await failure(push, 'remote_changed');
        await failure(preview, 'remote_changed');
        expect(google.steps.where((step) => step == 'PUT'), hasLength(1));
      }
    });

    test('an overwrite is never forced', () async {
      await failure(() => push(etag: '*'), 'remote_changed');
      await failure(() => push(etag: ''), 'remote_changed');
      for (final tag in ['*', null]) {
        google.on['GET'] = (request, _) =>
            google.reply(request, 200, _template, tag: tag);
        await failure(() => push(etag: tag ?? ''), 'unreachable');
        await failure(preview, 'unreachable');
      }
      expect(google.steps.toSet(), {'token', 'GET'});
    });

    test('a lost answer says to look again, and is not sent twice', () async {
      client = clientWith(timeout: const Duration(milliseconds: 400));
      final lost = <String, _Handler>{
        'no answer': (request, _) {},
        'dropped': (request, _) async =>
            (await request.response.detachSocket()).destroy(),
        'status 500': (request, _) =>
            google.refuse(request, 500, 'INTERNAL', 'oops'),
        'status 503, not JSON': (request, _) =>
            google.reply(request, 503, '<html>'),
        'saved, unreadable answer': (request, _) =>
            google.reply(request, 200, 'x'),
      };
      for (final MapEntry(key: name, value: handler) in lost.entries) {
        google
          ..seen.clear()
          ..on['PUT'] = handler;
        final error = await failure(push, 'unreachable');
        expect(error.message, contains('preview again'), reason: name);
        expect(google.steps, ['token', 'GET', 'PUT'], reason: name);
      }
    });
  });

  group('answers from Google', () {
    test(
      'the reason for a refused change is shown, without the token',
      () async {
        google.on['validate'] = (request, _) => google.refuse(
          request,
          400,
          'INVALID_ARGUMENT',
          '[VALIDATION_ERROR]: Invalid JSON\nfor iam. $_token',
        );
        final error = await failure(preview, 'rejected');
        expect(error.message, contains('Invalid JSON for iam.'));
      },
    );

    test('login and access problems say what to do', () async {
      for (final step in ['GET', 'validate', 'PUT']) {
        for (final (status, code, advice) in [
          (401, 'auth_failed', 'turned on'),
          (403, 'auth_failed', 'Firebase Remote Config Admin'),
          (404, 'rejected', 'project'),
          (413, 'too_large', 'too large'),
          (429, 'unreachable', 'Wait'),
        ]) {
          google.on
            ..clear()
            ..[step] = (request, _) =>
                google.refuse(request, status, 'X', 'details $_token');
          final error = await failure(step == 'PUT' ? push : preview, code);
          expect(error.message, contains(advice));
        }
      }
    });

    test('a server error while reading changes nothing', () async {
      google.on['GET'] = (request, _) =>
          google.refuse(request, 500, 'INTERNAL', 'oops');
      final error = await failure(push, 'unreachable');
      expect(error.message, contains('nothing was changed'));
    });

    test('a refused key', () async {
      google.on['token'] = (request, body) => google.reply(
        request,
        400,
        jsonEncode({'error': 'invalid_grant', 'error_description': body}),
      );
      await failure(preview, 'auth_failed');
      expect(google.steps, ['token']);
    });

    test('a broken login answer', () async {
      for (final (status, body) in [
        (500, '{}'),
        (429, '{}'),
        (200, '{}'),
        (200, '<html>'),
        (200, '{"access_token":"a\\nb","expires_in":1,"token_type":"Bearer"}'),
      ]) {
        google.on['token'] = (request, _) =>
            google.reply(request, status, body);
        await failure(preview, 'unreachable');
      }
      expect(google.steps.toSet(), {'token'});
    });

    test('no answer in time, at each step', () async {
      client = clientWith(timeout: const Duration(milliseconds: 300));
      for (final step in ['token', 'GET', 'validate']) {
        google.on
          ..clear()
          ..[step] = (request, _) {};
        await failure(preview, 'unreachable');
      }
    });

    test('nothing listening', () async {
      await google.stop();
      await failure(preview, 'unreachable');
    });

    test('a redirect is not followed', () async {
      final elsewhere = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => elsewhere.close(force: true));
      var visits = 0;
      elsewhere.listen((request) {
        visits++;
        unawaited(request.response.close());
      });
      for (final step in ['token', 'GET', 'validate']) {
        google.on
          ..clear()
          ..[step] = (request, _) => request.response.redirect(
            Uri.parse('http://127.0.0.1:${elsewhere.port}/'),
            status: HttpStatus.seeOther,
          );
        await failure(preview, 'unreachable');
      }
      expect(visits, 0);
    });

    test('no connection stays open afterwards', () async {
      await preview();
      final waited = Stopwatch()..start();
      while (google.openConnections > 0 && waited.elapsed.inSeconds < 5) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(google.openConnections, 0);
    });

    test('asks only for Remote Config access', () async {
      await preview();
      final assertion = Uri.splitQueryString(
        google.seen.first.body,
      )['assertion']!;
      final claims = jsonDecode(
        utf8.decode(
          base64Url.decode(base64Url.normalize(assertion.split('.')[1])),
        ),
      );
      expect(
        claims['scope'],
        'https://www.googleapis.com/auth/firebase.remoteconfig',
      );
      expect(claims['iss'], 'dashboard@demo-project.iam.example.com');
    });
  });

  group('key files', () {
    test('lists good keys and skips everything else', () {
      String at(String name) => p.join(keys.path, name);
      writeKey(at('another.json'), keyJson()..['project_id'] = 'other-1');
      writeKey(at('broken.json'), '{"type":');
      writeKey(at('list.json'), '[]');
      writeKey(at('user.json'), keyJson()..['type'] = 'authorized_user');
      writeKey(at('no-project.json'), keyJson()..remove('project_id'));
      writeKey(at('bad-project.json'), keyJson()..['project_id'] = '../x');
      writeKey(
        at('bad-key.json'),
        keyJson()..['private_key'] = privateKey.replaceAll('A', '%'),
      );
      writeKey(at('huge.json'), keyJson()..['x'] = 'x' * 70000);
      writeKey(at('notes.txt'), keyJson());
      writeKey(at('.json'), keyJson());
      Directory(at('folder.json')).createSync();
      writeKey(p.join(at('folder.json'), 'inner.json'), keyJson());

      final listed = client.listKeys();
      expect(
        [for (final key in listed) key.toJson()],
        [
          {'name': 'another', 'projectId': 'other-1'},
          {'name': 'demo', 'projectId': 'demo-project'},
        ],
      );
    });

    test('names a file it cannot use once, until it changes', () {
      final broken = p.join(keys.path, 'broken.json');
      File(broken).writeAsStringSync('{"private_key":"hidden"');
      final lines = <String>[];
      void list() => IOOverrides.runZoned(
        client.listKeys,
        stderr: () => _Lines(lines),
      );
      list();
      list();
      expect(lines, [contains(broken)]);
      expect(lines.single, isNot(contains('hidden')));
      File(broken).writeAsStringSync('still "hidden" and broken');
      list();
      expect(lines, hasLength(2));
      writeKey(broken, keyJson());
      list();
      expect(lines, hasLength(2));
      expect(client.listKeys(), hasLength(2));
    });

    test('follows a link only inside the folder', () async {
      final outside = writeKey(p.join(temp.path, 'out.json'), keyJson());
      Link(p.join(keys.path, 'escape.json')).createSync(outside.path);
      Link(p.join(keys.path, 'dangling.json')).createSync('nowhere');
      // Kubernetes mounts secrets like this.
      Directory(p.join(keys.path, '..data')).createSync();
      writeKey(p.join(keys.path, '..data', 'real.json'), keyJson());
      Link(p.join(keys.path, 'mounted.json')).createSync('..data/real.json');

      expect(
        [for (final key in client.listKeys()) key.name],
        [
          'demo',
          'mounted',
        ],
      );
      await failure(() => preview(key: 'escape'), 'key_not_found');
      expect((await preview(key: 'mounted')).parameterExists, isTrue);
    });

    test('a missing folder means no keys', () async {
      keys.deleteSync(recursive: true);
      expect(client.listKeys(), isEmpty);
      await failure(preview, 'key_not_found');
    });

    test('a name never reaches outside the folder', () async {
      writeKey(p.join(temp.path, 'out.json'), keyJson());
      for (final name in [
        '../out',
        '..%2Fout',
        p.join(temp.path, 'out'),
        '../keys/demo',
        './demo',
        'demo.json',
        'demo\u0000',
        'DEMO',
        '',
        '.',
      ]) {
        await failure(() => preview(key: name), 'key_not_found');
      }
      expect(google.seen, isEmpty);
    });

    test('a broken key file is reported without its content', () async {
      writeKey(
        p.join(keys.path, 'demo.json'),
        keyJson()..['private_key'] = privateKey.replaceFirst('\n', '\n%'),
      );
      await failure(preview, 'key_invalid');
      writeKey(p.join(keys.path, 'demo.json'), 'x$privateKey');
      await failure(preview, 'key_invalid');
      expect(google.seen, isEmpty);
    });

    test('addresses written in the key file are ignored', () async {
      final trap = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => trap.close(force: true));
      var visits = 0;
      trap.listen((request) {
        visits++;
        unawaited(request.response.close());
      });
      for (final address in [
        'http://127.0.0.1:${trap.port}/token',
        'file:///etc/passwd',
        'not a uri',
      ]) {
        writeKey(
          p.join(keys.path, 'demo.json'),
          keyJson()
            ..['token_uri'] = address
            ..['universe_domain'] = 'evil.example.com',
        );
        google.seen.clear();
        await preview();
        expect(google.steps, ['token', 'GET', 'validate']);
      }
      expect(visits, 0);
    });
  });
}
