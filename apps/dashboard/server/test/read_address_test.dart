import 'package:test/test.dart';

import 'support.dart';

void main() {
  late TestDashboard dashboard;

  setUp(() async {
    dashboard = TestDashboard();
    await dashboard.withShop();
  });

  Future<Answer> read({String? token, String? etag, String path = ''}) =>
      dashboard.send(
        'GET',
        path.isEmpty ? readProduction : path,
        headers: {
          'cookie': null,
          if (token != null) 'authorization': 'Bearer $token',
          'if-none-match': etag,
        },
      );

  Future<void> add(String id) => dashboard.ok(
    'POST',
    '$shopProduction/draft/messages',
    {'json': message(id)},
  );

  test('answers apps on the web, with an ETag', () async {
    final answer = await read();
    expect(answer.status, 200);
    expect(answer.text, '{"version":1,"messages":[]}');
    expect(answer.headers['etag'], matches(RegExp(r'^"[0-9a-f]{64}"$')));
    expect(answer.headers['cache-control'], 'public, no-cache');
    expect(answer.headers['access-control-allow-origin'], '*');
    expect(answer.headers['content-type'], startsWith('application/json'));
    final head = await dashboard.send('HEAD', readProduction);
    expect(head.headers['etag'], answer.headers['etag']);

    final preflight = await dashboard.send('OPTIONS', readProduction);
    expect(preflight.status, 204);
    expect(
      preflight.headers['access-control-allow-headers'],
      'Authorization, If-None-Match',
    );
    expect(preflight.headers['access-control-allow-origin'], '*');
  });

  test('304 needs no database, and ends with the next publish', () async {
    await add('hello');
    await dashboard.publish();
    final etag = (await read()).headers['etag'];
    dashboard.db.execute('ALTER TABLE envs RENAME TO hidden');
    for (final sent in ['$etag', 'W/$etag', '"old", $etag', '*']) {
      final same = await read(etag: sent);
      expect(same.status, 304, reason: sent);
      expect(same.text, isEmpty);
      expect(same.headers['etag'], etag);
      expect(same.headers['access-control-allow-origin'], '*');
    }
    expect((await read(etag: '"old"')).status, 200);
    dashboard.db.execute('ALTER TABLE hidden RENAME TO envs');

    await add('second');
    expect((await read(etag: etag)).status, 304);
    await dashboard.publish();
    final fresh = await read(etag: etag);
    expect(fresh.status, 200);
    expect(fresh.json['messages'], hasLength(2));
    await dashboard.ok('POST', '$shopProduction/versions/1/rollback', {
      'publishedNumber': 2,
    });
    expect((await read(etag: etag)).status, 304);
  });

  test('unknown addresses are 404', () async {
    for (final path in [
      '/v1/shop/nothing/messages.json',
      '/v1/nothing/production/messages.json',
      '/v1/shop/production/other.json',
      '/v1/shop/production',
      '/v1',
    ]) {
      final answer = await read(path: path);
      expect(answer.status, 404, reason: path);
      expect(answer.headers['access-control-allow-origin'], '*');
    }
    expect((await dashboard.send('POST', readProduction)).status, 404);
  });

  test('read tokens', () async {
    Future<dynamic> make(String env, String name) =>
        dashboard.ok('POST', '$env/tokens', {'name': name});
    final phones = await make(shopProduction, 'Phones');
    final token = phones['token'] as String;
    expect(token, matches(RegExp(r'^iam_[\w-]{43}$')));
    final other = (await make(shopStaging, 'Other'))['token'] as String;
    expect(await dashboard.ok('GET', '$shopProduction/tokens'), [
      {'id': phones['id'], 'name': 'Phones', 'createdAt': phones['createdAt']},
    ]);
    expect(
      '${dashboard.db.select('SELECT * FROM tokens').rows}',
      isNot(contains(token)),
    );

    final etag = (await read()).headers['etag'];
    await dashboard.ok('PATCH', shopProduction, {'requireToken': true});
    final right = await read(token: token);
    expect(right.status, 200);
    expect(right.headers['cache-control'], 'private, no-cache');
    expect((await read(token: token, etag: etag)).status, 304);
    for (final wrong in [null, '', 'iam_wrong', other, '$token x']) {
      final answer = await read(token: wrong, etag: etag);
      expect(answer.status, 401, reason: wrong);
      expect(answer.headers['access-control-allow-origin'], '*');
      expect(answer.text, isNot(contains('"messages"')));
    }
    expect((await read(path: '$readProduction?token=$token')).status, 401);

    expect(
      (await dashboard.send(
        'DELETE',
        '$shopStaging/tokens/${phones['id']}',
      )).status,
      404,
    );
    expect((await read(token: token)).status, 200);
    await dashboard.ok('DELETE', '$shopProduction/tokens/${phones['id']}');
    expect((await read(token: token)).status, 401);
    await dashboard.ok('PATCH', shopProduction, {'requireToken': false});
    expect((await read()).status, 200);
  });
}
