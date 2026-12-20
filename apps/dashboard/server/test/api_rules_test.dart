import 'dart:io';

import 'package:test/test.dart';

import 'support.dart';

/// Every request in the tables of `docs/api.md`.
List<(String, String)> documentedRoutes() {
  final text = File('../docs/api.md').readAsStringSync();
  return [
    for (final match in RegExp(
      '^\\| `(GET|POST|PUT|PATCH|DELETE) ([^`?]+)',
      multiLine: true,
    ).allMatches(text))
      (
        match[1]!,
        match[2]!
            .replaceFirst(RegExp(r'^E\b'), shopProduction)
            .replaceAll('{app}', 'shop')
            .replaceAll('{env}', 'production')
            .replaceAll(RegExp(r'\{\w+\}'), '1'),
      ),
  ];
}

void main() {
  test('nothing under /api answers without a login', () async {
    final dashboard = TestDashboard();
    final routes = documentedRoutes();
    expect(routes.length, greaterThanOrEqualTo(33));
    const open = ['/api/session', '/api/setup', '/api/login'];
    for (final (method, path) in [
      ...routes,
      ('GET', '/api'),
      ('GET', '/api/'),
      ('GET', '/api/unknown'),
      ('POST', '/api/session'),
      ('HEAD', '/api/apps'),
    ]) {
      if (open.contains(path) && method != 'POST' ||
          const ['/api/setup', '/api/login'].contains(path)) {
        continue;
      }
      for (final cookie in [null, 'iam_session=', 'iam_session=guess']) {
        dashboard.cookie = cookie;
        final answer = await dashboard.send(method, path, body: {});
        expect(answer.status, 401, reason: '$method $path');
        expect(answer.code, 'login_required', reason: '$method $path');
      }
    }
  });

  test('every documented request exists', () async {
    final dashboard = TestDashboard();
    await dashboard.withShop();
    for (final (method, path) in documentedRoutes()) {
      if (path == '/api/logout') continue;
      final answer = await dashboard.send(method, path, body: {});
      expect(
        answer.text,
        isNot(contains('This address does not exist')),
        reason: '$method $path',
      );
      expect(answer.status, isNot(500), reason: '$method $path');
    }
  });

  test('changes from other sites are refused', () async {
    final dashboard = TestDashboard();
    await dashboard.withShop();
    final changing = documentedRoutes().where((route) => route.$1 != 'GET');
    expect(changing.length, greaterThan(20));
    for (final (method, path) in changing) {
      for (final headers in [
        {'x-requested-with': null},
        {'x-requested-with': 'XMLHttpRequest'},
        {'origin': 'https://evil.example.com'},
        {'origin': 'http://localhost:81'},
        {'origin': 'null'},
        {'origin': ''},
      ]) {
        final answer = await dashboard.send(
          method,
          path,
          body: {'confirm': 'shop'},
          headers: headers,
        );
        expect(answer.status, 403, reason: '$method $path $headers');
        expect(answer.code, 'wrong_origin');
      }
    }
    expect(await dashboard.ok('GET', '/api/apps'), hasLength(1));
  });

  test('the own address is accepted', () async {
    final direct = TestDashboard();
    expect(
      (await direct.logIn(headers: {'origin': 'http://localhost'})).status,
      200,
    );
    expect(
      (await direct.logIn(
        headers: {
          'host': '192.0.2.7:8080',
          'origin': 'http://192.0.2.7:8080',
        },
      )).status,
      200,
    );
    final public = TestDashboard(
      settings: {'IAM_PUBLIC_URL': 'https://iam.example.com/'},
    );
    expect(
      (await public.logIn(
        headers: {'origin': 'https://iam.example.com'},
      )).status,
      200,
    );
    for (final origin in [
      'http://iam.example.com',
      'http://localhost',
      'chrome-extension://iam.example.com',
    ]) {
      expect((await public.logIn(headers: {'origin': origin})).status, 403);
    }
  });

  test('bad bodies get a plain answer', () async {
    final dashboard = TestDashboard();
    await dashboard.withShop();
    const path = '/api/apps';
    for (final raw in ['', 'x', '[]', '{}', '{"slug":1}', '[' * 100000]) {
      final answer = await dashboard.send('POST', path, raw: raw);
      expect(answer.status, 400, reason: raw.length < 20 ? raw : 'deep');
      expect(answer.code, 'bad_request');
    }
    final large = await dashboard.send(
      'POST',
      path,
      raw: '"${'x' * 1024 * 1024}"',
    );
    expect((large.status, large.code), (413, 'too_large'));
    expect(large.headers['x-content-type-options'], 'nosniff');
  });

  test('a fault in the server shows no details', () async {
    final dashboard = TestDashboard();
    await dashboard.withShop();
    dashboard.db.execute('DROP TABLE tokens');
    final answer = await dashboard.get('$shopProduction/tokens');
    expect((answer.status, answer.code), (500, 'server_error'));
    expect(answer.text, isNot(contains('tokens')));
  });
}
