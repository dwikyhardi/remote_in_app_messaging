import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_app/messages.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

import 'parity.dart';

// The whole way of a message: through the app's own client into the real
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

void main() {
  late http.Client client;
  late EnvApi env;
  late Uri readAddress;

  setUp(() async {
    client = CookieClient();
    addTearDown(client.close);
    final (url, code) = await startServer();
    final api = Api(client, url);
    await api.setup(code, 'sam', 'correct horse battery');
    await api.createApp('shop', 'Shop', {'production': 'Production'});
    final info = (await api.apps()).single.envs.single;
    env = api.env('shop', info.slug);
    readAddress = url.resolve(info.readPath);
  });

  Future<Version> publish() async {
    final draft = await env.draft();
    return await env.publish(
      draftRev: draft.draftRev,
      publishedNumber: draft.published?.number,
      note: '',
    );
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
      final draftRev = (await env.draft()).draftRev;
      await env.import(text, replace: true, draftRev: draftRev);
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
    for (final layout in layoutNames.keys) {
      await env.addMessage(newMessage(layout, layout));
    }
    final ids = layoutNames.keys.toList().reversed.toList();
    await env.reorder((await env.draft()).draftRev, ids);

    final before = (await env.draft()).find('modal')!;
    final sale = {
      ...before.json,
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
    await env.saveMessage('modal', before.rev, sale);
    await expectLater(
      env.saveMessage('sale', before.rev, before.json),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'stale')),
    );

    final drafts = (await env.draft()).messages;
    expect(
      [for (final message in drafts) message.id],
      [for (final id in ids) id == 'modal' ? 'sale' : id],
    );
    expect(jsonEquals(await received(), _nothing), isTrue);

    final first = await publish();
    final messages = (await received())['messages'] as List;
    expect(
      jsonEquals(messages, [for (final message in drafts) message.json]),
      isTrue,
    );
    expect(messages.where((m) => jsonEquals(m, sale)), hasLength(1));

    final gone = drafts.last;
    await env.deleteMessage(gone.id, gone.rev);
    final second = await publish();
    expect((await received())['messages'], hasLength(3));

    await env.rollback(first.number, second.number);
    expect(
      jsonEquals((await received())['messages'], messages),
      isTrue,
    );
  }, timeout: _slow);
}

const Map<String, Object> _nothing = {'version': 1, 'messages': <Object?>[]};

/// `dart run` compiles the server first.
const Timeout _slow = Timeout(Duration(minutes: 3));
