import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support.dart';

void main() {
  late TestDashboard dashboard;

  setUp(() async {
    dashboard = TestDashboard();
    await dashboard.withShop();
  });

  Future<String> export(String what) async {
    final answer = await dashboard.get('$shopProduction/export?$what');
    expect(answer.status, 200);
    return answer.text;
  }

  test('export gives back exactly what was imported', () async {
    const own = {
      'settings around messages':
          r'{"a":1.0,"messages":[{"id":"x","n":[1,1.0,1e2,-0.0,'
          r'9223372036854775807,0.30000000000000004,null,true,"é\ud800"]}],'
          r'"version":2,"z":{"b":{},"a":[]}}',
      'bare list': '[{"z":1,"id":"x","a":2.50}]',
      'empty': '{"messages":[]}',
      'empty bare list': '[]',
      'byte order mark': '\uFEFF{"messages":[{"id":"x"}],"version":1}',
    };
    final files = [
      File(
        '../../../packages/remote_in_app_messaging/example/assets/'
        'remote_messages.json',
      ),
      ...Directory('../samples')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.json')),
    ];
    final texts = {
      ...own,
      for (final file in files) file.path: file.readAsStringSync(),
    };
    var accepted = 0;
    for (final MapEntry(key: name, value: text) in texts.entries) {
      final answer = await dashboard.import(text);
      if (answer.status != 200) {
        // Samples of broken files are refused, and say why.
        expect(answer.status, anyOf(400, 422), reason: '$name ${answer.text}');
        expect(own.keys, isNot(contains(name)), reason: answer.text);
        continue;
      }
      accepted++;
      final expected = const JsonEncoder.withIndent(
        '  ',
      ).convert(jsonDecode(text.replaceFirst('\uFEFF', '')));
      final exported = await export('source=draft');
      expect(exported, '$expected\n', reason: name);
      // The example is already laid out this way, so not a byte may differ.
      if (name.endsWith('remote_messages.json')) {
        expect(exported.trim(), text.trim());
      }
    }
    expect(accepted, greaterThan(own.length));
  });

  test('the published file and older versions can be exported', () async {
    const first = '{"messages":[],"x":1.0}';
    await dashboard.import(first);
    expect(
      (await dashboard.get('$shopProduction/export?source=published')).status,
      404,
    );
    expect((await dashboard.publish()).status, 201);
    expect((await dashboard.get(readProduction)).text, first);
    await dashboard.import('{"messages":[],"x":2}');
    await dashboard.publish();
    expect(await export('source=published'), contains('"x": 2'));
    expect(await export('number=1'), contains('"x": 1.0'));
    final file = await dashboard.get('$shopProduction/export?number=1');
    expect(
      file.headers['content-disposition'],
      'attachment; filename="shop-production-v1.json"',
    );
    expect((await dashboard.get('$shopProduction/export')).status, 400);
  });

  test('append keeps what is there', () async {
    await dashboard.import('{"a":1,"messages":[{"id":"x"}]}');
    final added = await dashboard.import(
      '{"b":2,"messages":[{"id":"y"},{"id":"z"}]}',
      mode: 'append',
    );
    expect(added.json['settings'], {'a': 1});
    expect(
      [for (final m in added.json['messages'] as List) m['id']],
      ['x', 'y', 'z'],
    );

    final clash = await dashboard.import(
      '[{"id":"new"},{"id":"y"}]',
      mode: 'append',
    );
    expect((clash.status, clash.code), (422, 'invalid'));
    expect(clash.json['error']['issues'], hasLength(1));
    expect(clash.json['error']['issues'][0]['path'], 'messages[1].id');
    expect(jsonDecode(await export('source=draft'))['messages'], hasLength(3));
  });

  test('refused imports change nothing and say where', () async {
    await dashboard.import('[{"id":"keep"}]');
    for (final (text, status, path) in [
      ('{"messages":[{"id":"a","n":1e999}]}', 422, 'messages[0].n'),
      ('{"messages":[{"id":"a","id":"b"}]}', 422, 'messages[0].id'),
      ('{"messages":[],"messages":[]}', 422, 'messages'),
      ('{"messages":[{"id":"a"},{"id":"a"}]}', 422, 'messages[1].id'),
      ('{"messages":[{"id":"a"},7]}', 422, 'messages[1]'),
      ('{"messages":[{"id":".."}]}', 422, 'messages[0].id'),
      ('{"version":1}', 422, 'messages'),
      ('{"messages":{}}', 422, 'messages'),
      ('"text"', 422, 'messages'),
      ('null', 422, 'messages'),
      ('{"messages":[}', 400, null),
      ('[' * 70 + ']' * 70, 400, null),
      ('["${'x' * 5 * 1024 * 1024}"]', 413, null),
    ]) {
      final answer = await dashboard.import(text);
      final name = text.length < 50 ? text : text.substring(0, 20);
      expect(answer.status, status, reason: name);
      if (path != null) {
        expect(answer.json['error']['issues'][0]['path'], path, reason: name);
      }
    }
    expect(jsonDecode(await export('source=draft')), [
      {'id': 'keep'},
    ]);
    final noMode = await dashboard.send(
      'POST',
      '$shopProduction/import?draftRev=${await dashboard.draftRev()}',
      raw: '[]',
    );
    expect(noMode.status, 400);
  });

  test('stops looking after 100 problems', () async {
    final answer = await dashboard.import(
      '[${List.filled(5000, '{}').join(',')}]',
    );
    expect(answer.status, 422);
    expect(answer.json['error']['issues'], hasLength(100));
  });

  test('a 4 MB file is accepted', () async {
    final body = 'x' * 1000;
    final answer = await dashboard.import(
      jsonEncode([
        for (var i = 0; i < 4000; i++) {...message('m$i'), 'extra': body},
      ]),
    );
    expect(answer.status, 200);
    expect(answer.json['messages'], hasLength(4000));
  });
}
