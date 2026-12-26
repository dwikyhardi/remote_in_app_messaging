import 'package:iam_dashboard_server/src/remote_config/remote_config.dart';
import 'package:test/test.dart';

import 'support.dart';

const remote = '$shopProduction/remote-config';

void main() {
  late TestDashboard dashboard;

  setUp(() async {
    dashboard = TestDashboard();
    await dashboard.withShop();
    await dashboard.ok('POST', '$shopProduction/draft/messages', {
      'json': message('hello'),
    });
  });

  Future<Answer> send(String method, String path, [Object? body]) =>
      dashboard.send(method, '$remote$path', body: body);

  Future<void> setUpRemote([String parameter = 'messages']) =>
      dashboard.ok('PUT', remote, {'key': 'shop-key', 'parameter': parameter});

  test('previews and pushes the published messages only', () async {
    expect(await dashboard.ok('GET', remote), {
      'keys': [
        {'name': 'shop-key', 'projectId': 'example-project'},
      ],
      'settings': null,
      'lastPush': null,
    });
    expect((await send('POST', '/preview', {'number': 1})).status, 404);
    await setUpRemote();
    expect((await send('POST', '/preview', {'number': 1})).status, 409);
    expect(dashboard.remoteConfig.calls, isEmpty);

    await dashboard.publish();
    await dashboard.ok('POST', '$shopProduction/draft/messages', {
      'json': message('draft-only'),
    });
    final published = (await dashboard.get(readProduction)).text;
    final preview = await dashboard.ok('POST', '$remote/preview', {
      'number': 1,
    });
    expect(preview['after'], published);
    expect(
      (preview['key'], preview['parameter']),
      ('shop-key', 'messages'),
    );
    final push = await dashboard.ok('POST', '$remote/push', {
      'number': 1,
      'etag': preview['etag'],
      'key': preview['key'],
      'parameter': preview['parameter'],
    });
    expect(push, {
      'pushedAt': '2026-03-01T12:00:00.000Z',
      'templateVersion': '7',
    });
    expect(
      dashboard.remoteConfig.calls.last,
      'push shop-key messages etag-1 $published',
    );
    final state = await dashboard.ok('GET', remote);
    expect(state['settings'], {'key': 'shop-key', 'parameter': 'messages'});
    expect(state['lastPush'], {
      'number': 1,
      'pushedAt': '2026-03-01T12:00:00.000Z',
      'pushedBy': username,
    });

    await setUpRemote();
    expect((await dashboard.ok('GET', remote))['lastPush'], isNotNull);
    await setUpRemote('other');
    expect((await dashboard.ok('GET', remote))['lastPush'], isNull);
    await dashboard.ok('DELETE', remote);
    expect((await dashboard.ok('GET', remote))['settings'], isNull);
  });

  const body = {
    'number': 1,
    'etag': 'etag-1',
    'key': 'shop-key',
    'parameter': 'messages',
  };

  test('never pushes to a place that was not previewed', () async {
    await setUpRemote('other');
    await dashboard.publish();
    for (final wrong in [
      body,
      {...body, 'key': 'other-key', 'parameter': 'other'},
    ]) {
      final answer = await send('POST', '/push', wrong);
      expect((answer.status, answer.code), (409, 'stale'));
    }
    final missing = await send('POST', '/push', {'number': 1, 'etag': 'x'});
    expect((missing.status, missing.code), (400, 'bad_request'));
    expect(dashboard.remoteConfig.calls, isEmpty);
    await setUpRemote();
    expect((await send('POST', '/push', body)).status, 200);
  });

  test('a push is only recorded for the settings it used', () async {
    await setUpRemote();
    await dashboard.publish();
    dashboard.remoteConfig.duringPush = () => setUpRemote('other');
    expect((await send('POST', '/push', body)).status, 200);
    final state = await dashboard.ok('GET', remote);
    expect(state['settings']['parameter'], 'other');
    expect(state['lastPush'], isNull);

    await setUpRemote();
    dashboard.remoteConfig.duringPush = () => dashboard.ok(
      'DELETE',
      shopProduction,
      {'confirm': 'production'},
    );
    final push = await send('POST', '/push', body);
    expect((push.status, push.json['templateVersion']), (200, '7'));
  });

  test('refuses unknown keys and bad parameter names', () async {
    for (final (key, parameter) in [
      ('other-key', 'messages'),
      ('../shop-key', 'messages'),
      ('shop-key', ''),
      ('shop-key', '1st'),
      ('shop-key', 'a-b'),
      ('shop-key', 'a' * 257),
    ]) {
      final answer = await send('PUT', '', {
        'key': key,
        'parameter': parameter,
      });
      expect((answer.status, answer.code), (422, 'invalid'));
    }
  });

  test('a failed push is explained and not recorded', () async {
    await setUpRemote();
    await dashboard.publish();
    for (final (code, status, shown) in [
      ('remote_changed', 409, 'remote_changed'),
      ('too_large', 413, 'too_large'),
      ('auth_failed', 502, 'remote_config'),
      ('unreachable', 502, 'remote_config'),
    ]) {
      dashboard.remoteConfig.error = RemoteConfigException(code, 'A reason.');
      final answer = await send('POST', '/push', body);
      expect((answer.status, answer.code), (status, shown));
      expect(answer.json['error']['message'], 'A reason.');
    }
    expect((await dashboard.ok('GET', remote))['lastPush'], isNull);
  });
}
