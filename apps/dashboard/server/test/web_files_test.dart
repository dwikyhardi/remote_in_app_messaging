import 'dart:io';

import 'package:test/test.dart';

import 'support.dart';

void main() {
  late TestDashboard dashboard;

  void write(String path, String text) =>
      File(
          '${dashboard.folder.path}/$path',
        )
        ..createSync(recursive: true)
        ..writeAsStringSync(text);

  setUp(() {
    dashboard = TestDashboard();
    write('web/index.html', '<p>Hello</p>');
    write('web/main.dart.wasm', 'wasm');
    write('web/main.dart.wasm.br', 'br');
    write('web/main.dart.mjs', 'js');
    write('web/main.dart.mjs.gz', 'gzip');
    write('web/assets/a b.json', '{}');
    write('secret.txt', 'secret');
    Link(
      '${dashboard.folder.path}/web/link.txt',
    ).createSync('${dashboard.folder.path}/secret.txt');
    dashboard.restart();
  });

  test('serves files with their type, and / as the app', () async {
    final index = await dashboard.get('/');
    expect(index.status, 200);
    expect(index.text, '<p>Hello</p>');
    expect(index.headers['content-type'], 'text/html; charset=utf-8');
    expect(index.headers['cache-control'], 'no-cache');
    expect(index.headers['content-security-policy'], contains("'self'"));
    expect(index.headers['x-content-type-options'], 'nosniff');
    expect(index.headers['referrer-policy'], 'no-referrer');

    final wasm = await dashboard.get('/main.dart.wasm');
    expect(wasm.headers['content-type'], 'application/wasm');
    final mjs = await dashboard.get('/main.dart.mjs');
    expect(mjs.headers['content-type'], startsWith('text/javascript'));
    expect((await dashboard.get('/assets/a%20b.json')).text, '{}');
  });

  test('only files of the preview may be framed, by the dashboard', () async {
    write('web/preview/index.html', '<p>Hello</p>');
    dashboard.restart();
    // Nothing from elsewhere, and no inline styles, for the page itself.
    const strict =
        "default-src 'self'; script-src 'self'; style-src 'self'; "
        "img-src 'self'; connect-src 'self'; font-src 'self'; "
        "object-src 'none'; base-uri 'self'; form-action 'self'; "
        "frame-ancestors 'none'";
    final page = await dashboard.get('/index.html');
    final preview = await dashboard.get('/preview/index.html');
    expect(page.headers['content-security-policy'], strict);
    expect(page.headers['access-control-allow-origin'], isNull);
    // The same file elsewhere has the same headers, except these two.
    expect(preview.headers, {
      ...page.headers,
      'content-security-policy':
          "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; "
          "style-src 'self' 'unsafe-inline'; "
          "img-src 'self' data: blob: http: https:; "
          "connect-src 'self' data: blob: http: https:; "
          "font-src 'self' data:; object-src 'none'; base-uri 'self'; "
          "form-action 'self'; frame-ancestors 'self'",
      'access-control-allow-origin': '*',
    });

    for (final path in [
      '/', '/main.dart.mjs', '/previews', '/Preview/index.html', //
      '/assets/preview/x', '/nothing', '/healthz', '/api/session',
      '/api/preview/x',
    ]) {
      final answer = await dashboard.get(path);
      expect(
        answer.headers['content-security-policy'],
        strict,
        reason: path,
      );
      expect(
        answer.headers['access-control-allow-origin'],
        isNull,
        reason: path,
      );
    }
    // Apps read published files from anywhere, the preview or not.
    final read = await dashboard.get('/v1/preview/x');
    expect(read.headers['content-security-policy'], strict);
  });

  test('keeps only the hashed files of the page for good', () async {
    write('web/assets/index-Ab12.js', '1');
    write('web/preview/assets/FontManifest.json', '[]');
    dashboard.restart();
    expect(
      (await dashboard.get('/assets/index-Ab12.js')).headers['cache-control'],
      'public, max-age=31536000, immutable',
    );
    for (final path in [
      '/',
      '/index.html',
      '/preview/assets/FontManifest.json',
    ]) {
      final answer = await dashboard.get(path);
      expect(answer.headers['cache-control'], 'no-cache', reason: path);
    }
  });

  test('serves the packed file only to browsers that accept it', () async {
    Future<Answer> get(String path, String accept) => dashboard.send(
      'GET',
      path,
      headers: {'accept-encoding': accept},
    );
    final br = await get('/main.dart.wasm', 'gzip, deflate, br');
    expect(br.text, 'br');
    expect(br.headers['content-encoding'], 'br');
    expect(br.headers['content-type'], 'application/wasm');
    expect(br.headers['content-length'], '2');
    expect(br.headers['vary'], 'Accept-Encoding');

    final gz = await get('/main.dart.mjs', 'gzip;q=0.8');
    expect(gz.headers['content-encoding'], 'gzip');

    for (final accept in ['', 'gzip', 'br;q=0', 'brotli']) {
      final plain = await get('/main.dart.wasm', accept);
      expect(plain.text, 'wasm', reason: accept);
      expect(plain.headers['content-encoding'], isNull);
      expect(plain.headers['etag'], isNot(br.headers['etag']));
    }
  });

  test('answers 304 and HEAD', () async {
    final etag = (await dashboard.get('/')).headers['etag']!;
    final same = await dashboard.send(
      'GET',
      '/',
      headers: {'if-none-match': '"x", $etag'},
    );
    expect(same.status, 304);
    expect(same.text, isEmpty);
    final head = await dashboard.send('HEAD', '/');
    expect(head.status, 200);
    expect(head.text, isEmpty);
    expect(head.headers['content-length'], '12');
  });

  test('a short fault does not stay', () async {
    final file = File('${dashboard.folder.path}/web/main.dart.mjs');
    final hidden = file.renameSync('${file.path}.hidden');
    expect((await dashboard.get('/main.dart.mjs')).status, 500);
    hidden.renameSync(file.path);
    expect((await dashboard.get('/main.dart.mjs')).text, 'js');
  });

  test('nothing outside the folder can be read', () async {
    for (final path in [
      '/../secret.txt', '/..%2fsecret.txt', '/%2e%2e/secret.txt', //
      '/%2e%2e%2fsecret.txt', '/assets/..%2f..%2fsecret.txt',
      '/..%5csecret.txt', '/assets/%2e%2e/%2e%2e/secret.txt', '/link.txt',
      '//etc/passwd', '/%2fetc%2fpasswd', '/secret.txt', '/dashboard.db',
      '/assets', '/assets/', '/index.html/', '/index.html%00', '/nothing',
    ]) {
      final answer = await dashboard.get(path);
      expect(answer.status, 404, reason: path);
      expect(answer.text, isNot(contains('secret')), reason: path);
    }
    expect((await dashboard.send('POST', '/')).status, 404);
  });

  test('without the web app the API still works and / says why', () async {
    Directory('${dashboard.folder.path}/web').deleteSync(recursive: true);
    dashboard.restart();
    final root = await dashboard.get('/');
    expect(root.headers['content-type'], startsWith('text/plain'));
    expect(root.text, contains('IAM_WEB_DIR'));
    expect((await dashboard.get('/api/session')).status, 200);
    expect((await dashboard.get('/healthz')).json, {'status': 'ok'});
  });
}
