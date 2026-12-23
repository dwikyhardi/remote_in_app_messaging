import 'dart:convert';
import 'dart:io';

import 'package:iam_dashboard_server/src/auth.dart';
import 'package:iam_dashboard_server/src/config.dart';
import 'package:iam_dashboard_server/src/database.dart';
import 'package:iam_dashboard_server/src/remote_config/remote_config.dart';
import 'package:iam_dashboard_server/src/server.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const username = 'sam';
const password = 'a long password';

/// The hash of [password] with the lowest cost, so tests do not wait.
const cheapHash =
    r'$argon2id$v=19$m=256,t=2,p=1$c29tZXNhbHQ'
    r'$UAgac7CSgi3TDhMDn2Ae0DDNKN4tcT+JHsKogS4YyoI';

/// A temporary folder that is gone after the test.
Directory tempFolder() {
  final folder = Directory.systemTemp.createTempSync('iam_dashboard_test');
  addTearDown(() => folder.deleteSync(recursive: true));
  return folder;
}

typedef Answer = ({int status, Map<String, String> headers, String text});

extension AnswerJson on Answer {
  dynamic get json => jsonDecode(text);

  String get code => json['error']['code'] as String;
}

/// The whole program on a database file, without a network.
class TestDashboard {
  TestDashboard({
    bool withAccount = true,
    Map<String, String> settings = const {},
  }) : folder = tempFolder() {
    config = Config.load({
      'IAM_DATA_DIR': folder.path,
      'IAM_WEB_DIR': '${folder.path}/web',
      ...settings,
    });
    db = openDatabase(config.databasePath);
    addTearDown(db.close);
    if (withAccount) {
      db.execute(
        'INSERT INTO users (username, password_hash, created_at) '
        'VALUES (?, ?, ?)',
        [username, cheapHash, '2026-01-01T00:00:00.000Z'],
      );
    }
    restart();
  }

  final Directory folder;
  late final Config config;
  late final Database db;
  late Auth auth;
  late Handler _handler;
  final remoteConfig = FakeRemoteConfig();
  DateTime time = DateTime.utc(2026, 3, 1, 12);
  String? cookie;

  /// Forgets what a running program keeps in memory.
  void restart() {
    auth = Auth(db, sessionDays: config.sessionDays, now: () => time);
    _handler = dashboardHandler(
      config: config,
      db: db,
      auth: auth,
      remoteConfig: remoteConfig,
      now: () => time,
    );
  }

  /// Sends what the dashboard app would send. A null [headers] value leaves
  /// that header out.
  Future<Answer> send(
    String method,
    String path, {
    Object? body,
    String? raw,
    Map<String, String?> headers = const {},
    String ip = '192.0.2.1',
  }) async {
    final all = {
      'host': 'localhost',
      if (method != 'GET') 'x-requested-with': 'iam-dashboard',
      'cookie': cookie,
      ...headers,
    };
    final response = await _handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {
          for (final MapEntry(:key, :value) in all.entries) key: ?value,
        },
        body: raw ?? (body == null ? null : jsonEncode(body)),
        context: {'shelf.io.connection_info': _Connection(ip)},
      ),
    );
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null) cookie = setCookie.split(';').first;
    return (
      status: response.statusCode,
      headers: response.headers,
      text: await response.readAsString(),
    );
  }

  Future<Answer> get(String path) => send('GET', path);

  Future<Answer> logIn({
    String name = username,
    String secret = password,
    String ip = '192.0.2.1',
    Map<String, String?> headers = const {},
  }) => send(
    'POST',
    '/api/login',
    body: {'username': name, 'password': secret},
    ip: ip,
    headers: headers,
  );

  /// Sends a request that must work, and returns its JSON.
  Future<dynamic> ok(String method, String path, [Object? body]) async {
    final answer = await send(method, path, body: body);
    expect(
      answer.status,
      inInclusiveRange(200, 204),
      reason: '$method $path: ${answer.text}',
    );
    return answer.text.isEmpty ? null : answer.json;
  }

  /// Logs in and makes one app with two environments.
  Future<void> withShop() async {
    expect((await logIn()).status, 200);
    await ok('POST', '/api/apps', {
      'slug': 'shop',
      'name': 'Shop',
      'envs': [
        {'slug': 'production', 'name': 'Production'},
        {'slug': 'staging', 'name': 'Staging'},
      ],
    });
  }

  Future<int> draftRev([String env = shopProduction]) async =>
      (await ok('GET', '$env/draft'))['draftRev'] as int;

  Future<Answer> import(
    String text, {
    String mode = 'replace',
    String env = shopProduction,
  }) async => await send(
    'POST',
    '$env/import?mode=$mode&draftRev=${await draftRev(env)}',
    raw: text,
  );

  Future<Answer> publish({
    String env = shopProduction,
    String note = '',
  }) async {
    final draft = await ok('GET', '$env/draft');
    return await send(
      'POST',
      '$env/publish',
      body: {
        'draftRev': draft['draftRev'],
        'publishedNumber': draft['published']?['number'],
        'note': note,
      },
    );
  }
}

const shopProduction = '/api/apps/shop/envs/production';
const shopStaging = '/api/apps/shop/envs/staging';
const readProduction = '/v1/shop/production/messages.json';

/// A message without any problem.
Map<String, dynamic> message(String id, {String title = 'Hello'}) => {
  'id': id,
  'layout': 'modal',
  'trigger': {'type': 'on_launch'},
  'frequency': {'maxImpressions': 3},
  'variants': [
    {
      'weight': 1,
      'content': {
        'title': title,
        'body': 'Text',
        'primaryCta': {'label': 'OK', 'action': 'close'},
      },
    },
  ],
};

/// Stands in for Google.
class FakeRemoteConfig extends RemoteConfigClient {
  FakeRemoteConfig() : super(keysDir: Directory('unused'));

  final calls = <String>[];
  List<FirebaseKeyInfo> keys = const [
    FirebaseKeyInfo(name: 'shop-key', projectId: 'example-project'),
  ];
  RemoteConfigException? error;

  /// Runs while Google is "busy" with a push.
  Future<void> Function()? duringPush;

  @override
  List<FirebaseKeyInfo> listKeys() => keys;

  @override
  Future<RemoteConfigPreview> preview({
    required String keyName,
    required String parameter,
    required String value,
  }) async {
    calls.add('preview $keyName $parameter $value');
    if (error != null) throw error!;
    return RemoteConfigPreview(
      etag: 'etag-1',
      parameterExists: false,
      group: null,
      before: null,
      after: value,
      conditions: const [],
      totalChars: value.length,
      limitChars: 1000000,
    );
  }

  @override
  Future<String> push({
    required String keyName,
    required String parameter,
    required String value,
    required String etag,
  }) async {
    calls.add('push $keyName $parameter $etag $value');
    await duringPush?.call();
    if (error != null) throw error!;
    return '7';
  }
}

class _Connection implements HttpConnectionInfo {
  _Connection(String ip) : remoteAddress = InternetAddress(ip);

  @override
  final InternetAddress remoteAddress;

  @override
  int get remotePort => 50000;

  @override
  int get localPort => 8080;
}
