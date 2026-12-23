import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:iam_dashboard_flutter/rules/words.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

import 'parity.dart';

// The whole way of a message: through the dashboard's API into the real
// server, out of the address apps read, and into the package's parser.

/// Keeps the login cookie, which a browser does by itself.
class CookieClient extends http.BaseClient {
  final _client = http.Client();
  String? _cookie;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_cookie case final cookie?) request.headers['Cookie'] = cookie;
    final answer = await _client.send(request);
    _cookie = answer.headers['set-cookie']?.split(';').first ?? _cookie;
    return answer;
  }

  @override
  void close() => _client.close();
}

/// Starts the server program from source. It is stopped after the tests.
Future<(Uri, String)> startServer() async {
  final data = Directory.systemTemp.createTempSync('iam_parity');
  addTearDown(() => data.deleteSync(recursive: true));
  final server = await Process.start(
    '${Platform.environment['FLUTTER_ROOT']}/bin/dart',
    ['run', 'bin/iam_dashboard.dart'],
    workingDirectory: '../server',
    environment: {
      'IAM_HOST': '127.0.0.1',
      'IAM_PORT': '0',
      'IAM_DATA_DIR': data.path,
      'IAM_WEB_DIR': data.path,
      'IAM_PUBLIC_URL': '',
      'IAM_CONFIG_FILE': '',
    },
  );
  addTearDown(() async {
    server.kill();
    await server.exitCode;
  });
  final errors = server.stderr.transform(utf8.decoder).join();
  final printed = StringBuffer();
  await for (final text in server.stdout.transform(utf8.decoder)) {
    printed.write(text);
    final url = RegExp(r'Listening on (\S+)\n').firstMatch('$printed')?[1];
    final code = RegExp(r'Setup code: (\S+)\n').firstMatch('$printed')?[1];
    if (url != null && code != null) return (Uri.parse(url), code);
  }
  fail('The server did not start:\n$printed${await errors}');
}

typedef Json = Map<String, dynamic>;

/// What the web page sends to the API of one environment.
class EnvApi {
  EnvApi(this._client, this._at);

  final http.Client _client;
  final Uri _at;

  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    String? text,
  }) async {
    final request = http.Request(method, _at.resolve(path))
      ..headers['X-Requested-With'] = 'iam-dashboard';
    if (body != null || text != null) {
      request
        ..headers['Content-Type'] = 'application/json'
        ..body = text ?? jsonEncode(body);
    }
    final answer = await http.Response.fromStream(await _client.send(request));
    final json = answer.body.isEmpty ? null : jsonDecode(answer.body);
    if (answer.statusCode >= 400) throw ApiException(json['error']['code']);
    return json;
  }

  Future<Json> draft() async => await send('GET', 'draft') as Json;

  Future<int> draftRev() async => (await draft())['draftRev'] as int;

  /// The message with [id] in the drafts, with its `rev` and `json`.
  Future<Json?> find(String id) async => [
    for (final message in (await draft())['messages'] as List)
      if (message['id'] == id) message as Json,
  ].firstOrNull;
}

class ApiException implements Exception {
  ApiException(this.code);

  final Object? code;
}

Json newMessage(String layout, String id) => {
  'id': id,
  'enabled': true,
  'layout': layout,
  'trigger': {'type': 'on_launch'},
  'frequency': {'maxImpressions': 1, 'dismissBehavior': 'do_not_show_again'},
  'variants': [
    {
      'weight': 100,
      'content': layout == 'image_only_modal'
          ? {'imageUrl': ''}
          : {
              'title': 'Title of your message',
              'body': 'Say in one or two sentences what is new.',
              'primaryCta': {'label': 'OK', 'action': 'close'},
            },
    },
  ],
};

void main() {
  late http.Client client;
  late EnvApi env;
  late Uri readAddress;

  setUp(() async {
    client = CookieClient();
    addTearDown(client.close);
    final (url, code) = await startServer();
    final api = EnvApi(client, url.resolve('/api/'));
    await api.send(
      'POST',
      'setup',
      body: {
        'token': code,
        'username': 'sam',
        'password': 'correct horse battery',
      },
    );
    await api.send(
      'POST',
      'apps',
      body: {
        'slug': 'shop',
        'name': 'Shop',
        'envs': [
          {'slug': 'production', 'name': 'Production'},
        ],
      },
    );
    final apps = await api.send('GET', 'apps') as List;
    env = EnvApi(client, url.resolve('/api/apps/shop/envs/production/'));
    readAddress = url.resolve(apps.single['envs'].single['readPath'] as String);
  });

  Future<Json> publish() async {
    final draft = await env.draft();
    return await env.send(
      'POST',
      'publish',
      body: {
        'draftRev': draft['draftRev'],
        'publishedNumber': draft['published']?['number'],
        'note': '',
      },
    ) as Json;
  }

  /// What an app receives, after the real package has read it.
  Future<dynamic> received() async {
    final answer = await http.get(readAddress);
    expect(answer.statusCode, 200);
    final text = utf8.decode(answer.bodyBytes);
    expectPackageReads(text);
    return jsonDecode(text);
  }

  test('the package reads every published file unchanged', () async {
    final files = [
      for (final file in Directory('../samples/valid').listSync())
        if (file is File && file.path.endsWith('.json')) file,
      File(
        '../../../packages/remote_in_app_messaging/example/assets/'
        'remote_messages.json',
      ),
    ];
    expect(files.length, greaterThan(5));
    for (final file in files) {
      final text = file.readAsStringSync();
      await env.send(
        'POST',
        'import?mode=replace&draftRev=${await env.draftRev()}',
        text: text,
      );
      await publish();
      // As text, because 1 and 1.0 are equal in Dart.
      expect(
        jsonEncode(await received()),
        jsonEncode(jsonDecode(text)),
        reason: file.path,
      );
    }
  }, timeout: _slow);

  test('the package reads what was written in the dashboard', () async {
    final layouts = messageWords.fields['layout']!.choices.keys;
    for (final layout in layouts) {
      await env.send(
        'POST',
        'draft/messages',
        body: {'json': newMessage(layout, layout)},
      );
    }
    final ids = layouts.toList().reversed.toList();
    await env.send(
      'PUT',
      'draft/order',
      body: {'draftRev': await env.draftRev(), 'ids': ids},
    );

    final before = (await env.find('modal'))!;
    final sale = {
      ...before['json'] as Json,
      'id': 'sale',
      'trigger': {
        'type': 'on_event',
        'eventName': 'order_paid',
        'eventParamsMatch': {'tier': 'gold', 'amount': 25, 'gift': null},
      },
      'variants': [
        for (final (i, title) in ['Größe 🎉', 'セール'].indexed)
          {
            'weight': 30 + i,
            'content': {
              'title': title,
              'style': {'titleBottomSpacing': 8.5},
            },
          },
      ],
      'fromTheFuture': {'x': 1},
    };
    Future<void> save(String id, Json json) => env.send(
      'PUT',
      'draft/messages/$id',
      body: {'rev': before['rev'], 'json': json},
    );
    await save('modal', sale);
    await expectLater(
      save('sale', before['json'] as Json),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'stale')),
    );

    final drafts = [
      for (final message in (await env.draft())['messages'] as List)
        message as Json,
    ];
    expect(
      [for (final message in drafts) message['id']],
      [for (final id in ids) id == 'modal' ? 'sale' : id],
    );
    expect(jsonEquals(await received(), _nothing), isTrue);

    final first = await publish();
    final messages = (await received())['messages'] as List;
    expect(
      jsonEquals(messages, [for (final message in drafts) message['json']]),
      isTrue,
    );
    expect(messages.where((m) => jsonEquals(m, sale)), hasLength(1));

    final gone = drafts.last;
    await env.send(
      'DELETE',
      'draft/messages/${gone['id']}?rev=${gone['rev']}',
    );
    final second = await publish();
    expect((await received())['messages'], hasLength(3));

    await env.send(
      'POST',
      'versions/${first['number']}/rollback',
      body: {'publishedNumber': second['number']},
    );
    expect(
      jsonEquals((await received())['messages'], messages),
      isTrue,
    );
  }, timeout: _slow);
}

const Map<String, Object> _nothing = {'version': 1, 'messages': <Object?>[]};

/// `dart run` compiles the server first.
const Timeout _slow = Timeout(Duration(minutes: 3));
