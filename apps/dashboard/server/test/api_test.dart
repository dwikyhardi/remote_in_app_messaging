import 'dart:convert';

import 'package:test/test.dart';

import 'support.dart';

void main() {
  late TestDashboard dashboard;

  setUp(() async {
    dashboard = TestDashboard();
    await dashboard.withShop();
  });

  Future<dynamic> add(String id, {String env = shopProduction}) =>
      dashboard.ok('POST', '$env/draft/messages', {'json': message(id)});

  Future<List<Object?>> ids([String env = shopProduction]) async {
    final draft = await dashboard.ok('GET', '$env/draft');
    return [for (final entry in draft['messages'] as List) entry['id']];
  }

  void expectError(Answer answer, int status, String code) =>
      expect((answer.status, answer.code), (status, code));

  group('apps and environments', () {
    test('are made, renamed and deleted', () async {
      expect(await dashboard.ok('GET', '/api/apps'), [
        {
          'slug': 'shop',
          'name': 'Shop',
          'envs': [
            {
              'slug': 'production',
              'name': 'Production',
              'requireToken': false,
              'publishedNumber': null,
              'messageCount': 0,
              'readPath': '/v1/shop/production/messages.json',
            },
            isA<Map<String, dynamic>>(),
          ],
        },
      ]);
      final renamed = await dashboard.ok('PATCH', '/api/apps/shop', {
        'name': ' Big shop ',
      });
      expect(renamed['name'], 'Big shop');
      final env = await dashboard.ok('POST', '/api/apps/shop/envs', {
        'slug': 'test',
        'name': 'Test',
      });
      expect(env['readPath'], '/v1/shop/test/messages.json');
      final changed = await dashboard.ok('PATCH', '/api/apps/shop/envs/test', {
        'requireToken': true,
      });
      expect((changed['name'], changed['requireToken']), ('Test', true));

      for (final path in ['/api/apps/shop/envs/test', '/api/apps/shop']) {
        final unsure = await dashboard.send(
          'DELETE',
          path,
          body: {'confirm': 'something'},
        );
        expectError(unsure, 422, 'invalid');
      }
      await add('hello');
      await dashboard.publish();
      await dashboard.ok('DELETE', '/api/apps/shop/envs/test', {
        'confirm': 'test',
      });
      await dashboard.ok('DELETE', '/api/apps/shop', {'confirm': 'shop'});
      expect(await dashboard.ok('GET', '/api/apps'), isEmpty);
      expect(dashboard.db.select('SELECT 1 FROM messages'), isEmpty);
      expect(dashboard.db.select('SELECT 1 FROM versions'), isEmpty);
      expect((await dashboard.get(readProduction)).status, 404);
    });

    test('refuse bad and taken short names, and change nothing', () async {
      Future<Answer> addApp(String slug, List<Object> envs) => dashboard.send(
        'POST',
        '/api/apps',
        body: {'slug': slug, 'name': 'New', 'envs': envs},
      );
      const env = {'slug': 'live', 'name': 'Live'};
      for (final slug in ['', 'Shop', '-a', 'a b', 'a/b', '..', 'a' * 64]) {
        expectError(await addApp(slug, [env]), 422, 'invalid');
      }
      expectError(await addApp('shop', [env]), 409, 'taken');
      expectError(await addApp('new', [env, env]), 409, 'taken');
      expectError(await addApp('new', []), 422, 'invalid');
      expect(await dashboard.ok('GET', '/api/apps'), hasLength(1));
      expectError(
        await dashboard.send(
          'POST',
          '/api/apps/shop/envs',
          body: {
            'slug': 'staging',
            'name': 'Again',
          },
        ),
        409,
        'taken',
      );
      expectError(
        await dashboard.get('/api/apps/none/envs/x/draft'),
        404,
        'not_found',
      );
    });

    test('stay separate, also with the same names', () async {
      await dashboard.ok('POST', '/api/apps', {
        'slug': 'bank',
        'name': 'Bank',
        'envs': [
          {'slug': 'production', 'name': 'Production'},
        ],
      });
      const bank = '/api/apps/bank/envs/production';
      await add('hello');
      await add('hello', env: bank);
      await add('second', env: bank);
      await dashboard.publish();
      expect(await ids(), ['hello']);
      expect(await ids(shopStaging), isEmpty);
      expect(await ids(bank), ['hello', 'second']);
      expect(
        (await dashboard.get('/v1/bank/production/messages.json')).text,
        '{"version":1,"messages":[]}',
      );
      expect(await dashboard.ok('GET', '$bank/versions'), isEmpty);
      await dashboard.ok('DELETE', '/api/apps/bank', {'confirm': 'bank'});
      expect(await ids(), ['hello']);
    });
  });

  group('drafts', () {
    test('messages are added, changed, renamed and deleted', () async {
      final first = await add('hello');
      expect(first['json'], message('hello'));
      expect(first['issues'], isEmpty);
      await add('second');

      final changed = await dashboard.ok(
        'PUT',
        '$shopProduction/draft/messages/hello',
        {'rev': first['rev'], 'json': message('hi/there ü?')},
      );
      expect(changed['rev'], greaterThan(first['rev'] as int));
      expect(await ids(), ['hi/there ü?', 'second']);
      final address =
          '$shopProduction/draft/messages/${Uri.encodeComponent('hi/there ü?')}';
      await dashboard.ok('DELETE', '$address?rev=${changed['rev']}');
      expect(await ids(), ['second']);
    });

    test('may hold mistakes, which are reported', () async {
      final broken = await dashboard.ok(
        'POST',
        '$shopProduction/draft/messages',
        {
          'json': {'id': 'broken', 'layout': 'hologram', 'unknown': 1.5},
        },
      );
      expect(broken['json']['unknown'], 1.5);
      expect(broken['issues'], isNotEmpty);
      expect(broken['issues'][0]['level'], 'error');
    });

    test('refuse entries without an id of their own', () async {
      await add('hello');
      final second = await add('second');
      for (final (json, code) in [
        ({'layout': 'modal'}, 'missing_id'),
        ({'id': ''}, 'missing_id'),
        ({'id': 5}, 'missing_id'),
        ({'id': 'hello'}, 'duplicate_id'),
        // Addresses leave these two out, so nothing could change them later.
        ({'id': '.'}, 'unusable_id'),
        ({'id': '..'}, 'unusable_id'),
      ]) {
        final added = await dashboard.send(
          'POST',
          '$shopProduction/draft/messages',
          body: {'json': json},
        );
        expectError(added, 422, 'invalid');
        expect(added.json['error']['issues'][0]['code'], code);
        expect(added.json['error']['issues'][0]['path'], 'id');
        final changed = await dashboard.send(
          'PUT',
          '$shopProduction/draft/messages/second',
          body: {'rev': second['rev'], 'json': json},
        );
        expectError(changed, 422, 'invalid');
      }
      expect(await ids(), ['hello', 'second']);
    });

    test('old values change nothing', () async {
      final first = await add('hello');
      await add('second');
      final rev = first['rev'] as int;
      await dashboard.ok('PUT', '$shopProduction/draft/messages/hello', {
        'rev': rev,
        'json': message('hello', title: 'Newer'),
      });
      await dashboard.publish();
      final before = (await dashboard.get('$shopProduction/draft')).text;
      final draftRev = await dashboard.draftRev();

      Future<Answer> send(String method, String path, [Object? body]) =>
          dashboard.send(method, '$shopProduction$path', body: body);
      final stale = draftRev - 1;
      for (final answer in [
        await send('PUT', '/draft/messages/hello', {
          'rev': rev,
          'json': message('hello'),
        }),
        await send('DELETE', '/draft/messages/hello?rev=$rev'),
        await send('PUT', '/draft/order', {
          'draftRev': stale,
          'ids': ['second', 'hello'],
        }),
        await send('POST', '/draft/discard', {'draftRev': stale}),
        await send('POST', '/versions/1/to-draft', {'draftRev': stale}),
        await send('POST', '/import?mode=replace&draftRev=$stale', []),
        await send('POST', '/import?mode=append&draftRev=$stale', []),
        await send('POST', '/publish', {
          'draftRev': stale,
          'publishedNumber': 1,
          'note': '',
        }),
        await send('POST', '/publish', {
          'draftRev': draftRev,
          'publishedNumber': null,
          'note': '',
        }),
        await send('POST', '/versions/1/rollback', {'publishedNumber': 2}),
      ]) {
        expectError(answer, 409, 'stale');
      }
      expect((await dashboard.get('$shopProduction/draft')).text, before);
      expect(
        await dashboard.ok('GET', '$shopProduction/versions'),
        hasLength(1),
      );
    });

    test('an environment made again does not accept old numbers', () async {
      await add('hello');
      final old = await dashboard.draftRev();
      expect(old, lessThan(1 << 53));
      await dashboard.ok('DELETE', shopProduction, {'confirm': 'production'});
      dashboard.time = dashboard.time.add(const Duration(seconds: 1));
      await dashboard.ok('POST', '/api/apps/shop/envs', {
        'slug': 'production',
        'name': 'Production',
      });
      await add('new');
      expectError(
        await dashboard.send(
          'POST',
          '$shopProduction/import?mode=replace&draftRev=$old',
          raw: '[]',
        ),
        409,
        'stale',
      );
      expect(await ids(), ['new']);
    });

    test('a message made again does not accept the old rev', () async {
      final first = await add('hello');
      await dashboard.ok(
        'DELETE',
        '$shopProduction/draft/messages/hello?rev=${first['rev']}',
      );
      await add('hello');
      expectError(
        await dashboard.send(
          'PUT',
          '$shopProduction/draft/messages/hello',
          body: {'rev': first['rev'], 'json': message('hello')},
        ),
        409,
        'stale',
      );
    });

    test('keep the order they are given', () async {
      for (final id in ['a', 'b', 'c']) {
        await add(id);
      }
      Future<Answer> order(List<String> ids) async => await dashboard.send(
        'PUT',
        '$shopProduction/draft/order',
        body: {'draftRev': await dashboard.draftRev(), 'ids': ids},
      );
      expect((await order(['c', 'a', 'b'])).status, 200);
      expect(await ids(), ['c', 'a', 'b']);
      await add('d');
      expect(await ids(), ['c', 'a', 'b', 'd']);
      for (final wrong in [
        ['a', 'b', 'c'],
        ['a', 'b', 'c', 'c'],
        ['a', 'b', 'c', 'd', 'd'],
        ['a', 'b', 'c', 'x'],
      ]) {
        expectError(await order(wrong), 422, 'invalid');
      }
      expect(await ids(), ['c', 'a', 'b', 'd']);
    });

    test('keep numbers a browser cannot hold', () async {
      final imported = await dashboard.import(
        '{"version":1,"messages":[{"id":"a","x":1.0,"big":9007199254740993}]}',
      );
      final rev = imported.json['messages'][0]['rev'];
      final answer = await dashboard.send(
        'PUT',
        '$shopProduction/draft/messages/a',
        raw:
            '{"rev":$rev,"json":{"id":"a","x":1,"big":9007199254740992,'
            '"new":2}}',
      );
      expect(answer.status, 200);
      expect(
        (await dashboard.get('$shopProduction/draft')).text,
        contains('{"id":"a","x":1.0,"big":9007199254740993,"new":2}'),
      );
      final tooLarge = await dashboard.send(
        'PUT',
        '$shopProduction/draft/messages/a',
        raw:
            '{"rev":${answer.json['rev']},'
            '"json":{"id":"a","new":1e999}}',
      );
      expectError(tooLarge, 422, 'invalid');
      expect(tooLarge.json['error']['issues'][0]['path'], 'new');
    });
  });

  group('publishing', () {
    test('reaches apps, and drafts never do', () async {
      await add('hello');
      expect(
        (await dashboard.get(readProduction)).text,
        '{"version":1,"messages":[]}',
      );
      final version = await dashboard.publish(note: 'First');
      expect(version.status, 201);
      expect(version.json, {
        'number': 1,
        'kind': 'publish',
        'sourceNumber': null,
        'note': 'First',
        'createdAt': '2026-03-01T12:00:00.000Z',
        'createdBy': username,
        'messageCount': 1,
        'current': true,
      });
      final read = await dashboard.get(readProduction);
      expect(read.json, {
        'version': 1,
        'messages': [message('hello')],
      });
      await add('draft-only');
      expect((await dashboard.get(readProduction)).text, read.text);
      final draft = await dashboard.ok('GET', '$shopProduction/draft');
      expect(draft['published'], {
        'number': 1,
        'publishedAt': '2026-03-01T12:00:00.000Z',
        'document': read.json,
      });
      expectError(
        await dashboard.publish(env: shopStaging),
        409,
        'nothing_to_publish',
      );
    });

    test('is refused while a message has an error', () async {
      await add('hello');
      await dashboard.publish();
      await dashboard.ok('POST', '$shopProduction/draft/messages', {
        'json': {'id': 'broken', 'layout': 'hologram'},
      });
      final refused = await dashboard.publish();
      expectError(refused, 422, 'invalid');
      expect(
        refused.json['error']['issues'][0]['path'],
        startsWith('messages[1].'),
      );
      expect(
        (await dashboard.get(readProduction)).json['messages'],
        hasLength(1),
      );
    });

    test(
      'is refused while a link could run code, and the live one stays',
      () async {
        await add('hello');
        await dashboard.publish();
        final saved = await dashboard.ok(
          'POST',
          '$shopProduction/draft/messages',
          {
            'json': {
              'id': 'sneaky',
              'variants': [
                {
                  'content': {
                    'title': 'Hi',
                    'primaryCta': {
                      'label': 'Open',
                      'action': 'deep_link',
                      'url': 'JavaScript:alert(1)',
                    },
                  },
                },
              ],
            },
          },
        );
        // Drafts may hold errors: the editor shows it and says what to do.
        expect(saved['issues'][0]['code'], 'unsafe_address');
        final refused = await dashboard.publish();
        expectError(refused, 422, 'invalid');
        expect(refused.json['error']['issues'][0]['code'], 'unsafe_address');
        expect(
          (await dashboard.get(readProduction)).json['messages'],
          hasLength(1),
        );
      },
    );

    test('needs a change', () async {
      await add('hello');
      expect((await dashboard.publish()).status, 201);
      expectError(await dashboard.publish(), 409, 'nothing_to_publish');
    });

    test('rollback makes a new version and leaves the draft', () async {
      await add('hello');
      await dashboard.publish();
      final first = (await dashboard.get(readProduction)).text;
      await add('second');
      await dashboard.publish();
      await add('draft-only');
      final draft = await ids();

      final back = await dashboard.ok(
        'POST',
        '$shopProduction/versions/1/rollback',
        {'publishedNumber': 2},
      );
      expect(
        (back['number'], back['kind'], back['sourceNumber']),
        (
          3,
          'rollback',
          1,
        ),
      );
      expect((await dashboard.get(readProduction)).text, first);
      expect(await ids(), draft);
      final versions =
          await dashboard.ok('GET', '$shopProduction/versions') as List;
      expect([for (final v in versions) v['number']], [3, 2, 1]);
      expect([for (final v in versions) v['current']], [true, false, false]);
      final second = await dashboard.ok('GET', '$shopProduction/versions/2');
      expect(second['document']['messages'], hasLength(2));
      expect((await dashboard.get('$shopProduction/versions/9')).status, 404);
      expectError(
        await dashboard.send(
          'POST',
          '$shopProduction/versions/3/rollback',
          body: {'publishedNumber': 3},
        ),
        409,
        'nothing_to_publish',
      );
    });

    test('rollback is refused when today\'s checks find an error', () async {
      await add('hello');
      await dashboard.publish();
      await add('second');
      await dashboard.publish();
      // As if version 1 was published before the checks became stricter.
      final row = dashboard.db
          .select('SELECT rowid, document FROM versions WHERE number = 1')
          .singleWhere((row) => (row['document'] as String).contains('hello'));
      final old = jsonDecode(row['document'] as String) as Map;
      ((old['messages'] as List).single['variants'][0]['content']
          as Map)['primaryCta'] = {
        'label': 'Open',
        'action': 'deep_link',
        'url': 'JavaScript:alert(1)',
      };
      dashboard.db.execute('UPDATE versions SET document = ? WHERE rowid = ?', [
        jsonEncode(old),
        row['rowid'],
      ]);
      final served = (await dashboard.get(readProduction)).text;

      final refused = await dashboard.send(
        'POST',
        '$shopProduction/versions/1/rollback',
        body: {'publishedNumber': 2},
      );
      expectError(refused, 422, 'invalid');
      final error = refused.json['error'];
      expect(
        error['message'],
        allOf(
          startsWith(
            'Version 1 cannot be made live again. Message "hello", link '
            '"JavaScript:alert(1)": Apps refuse an address',
          ),
          endsWith(
            'Open version 1, choose Copy into drafts, fix it in the editor, '
            'and publish.',
          ),
        ),
      );
      expect(error['issues'][0]['code'], 'unsafe_address');
      expect((await dashboard.get(readProduction)).text, served);
      final versions =
          await dashboard.ok('GET', '$shopProduction/versions') as List;
      expect([for (final v in versions) v['number']], [2, 1]);
    });

    test('discard and to-draft replace the draft', () async {
      Future<Answer> discard() async => await dashboard.send(
        'POST',
        '$shopProduction/draft/discard',
        body: {'draftRev': await dashboard.draftRev()},
      );
      await add('hello');
      expectError(await discard(), 404, 'not_found');
      expect(await ids(), ['hello']);
      await dashboard.publish();
      await add('second');
      await dashboard.publish();
      await add('third');
      expect((await discard()).status, 200);
      expect(await ids(), ['hello', 'second']);
      expectError(await dashboard.publish(), 409, 'nothing_to_publish');
      final old = await dashboard.ok(
        'POST',
        '$shopProduction/versions/1/to-draft',
        {'draftRev': await dashboard.draftRev()},
      );
      expect(old['messages'], hasLength(1));
      expect(old['published']['number'], 2);
    });

    test('a crash in the middle leaves nothing half done', () async {
      await add('hello');
      await dashboard.publish();
      await add('second');
      final draft = (await dashboard.get('$shopProduction/draft')).text;
      final read = (await dashboard.get(readProduction)).text;

      // FAIL keeps what the statement did so far, like a crash would.
      dashboard.db.execute(
        'CREATE TRIGGER crash AFTER INSERT ON versions '
        "BEGIN SELECT RAISE(FAIL, 'crash'); END",
      );
      expect((await dashboard.publish()).status, 500);
      dashboard.db.execute(
        'CREATE TRIGGER crash2 AFTER INSERT ON messages '
        "WHEN new.id = 'b' BEGIN SELECT RAISE(FAIL, 'crash'); END",
      );
      final import = await dashboard.import('[{"id":"a"},{"id":"b"}]');
      expect(import.status, 500);

      dashboard.restart();
      expect((await dashboard.get(readProduction)).text, read);
      expect((await dashboard.get('$shopProduction/draft')).text, draft);
      dashboard.db
        ..execute('DROP TRIGGER crash')
        ..execute('DROP TRIGGER crash2');
      expect((await dashboard.publish()).json['number'], 2);
    });
  });
}
