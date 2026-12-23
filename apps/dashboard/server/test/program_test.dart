@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:iam_dashboard_server/src/database.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The program as a person runs it.
class Program {
  Program._(this._process, this.output, this.errors, this.port);

  static Future<Program> start(Map<String, String> settings) async {
    final process = await launch(['serve'], settings);
    final output = <String>[];
    final listening = Completer<int>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            output.add(line);
            final port = RegExp(r'^Listening on .*:(\d+)$')
                .firstMatch(line)?[1];
            if (port != null) listening.complete(int.parse(port));
          },
          onDone: () {
            if (!listening.isCompleted) listening.completeError('It stopped.');
          },
        );
    final errors = <String>[];
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(errors.add);
    return Program._(process, output, errors, await listening.future);
  }

  static Future<Process> launch(
    List<String> args,
    Map<String, String> settings,
  ) async {
    final process = await Process.start(
      Platform.resolvedExecutable,
      ['run', 'bin/iam_dashboard.dart', ...args],
      environment: {'IAM_PORT': '0', ...settings},
    );
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    return process;
  }

  final Process _process;
  final List<String> output;
  final List<String> errors;
  final int port;
  final client = HttpClient();
  String cookie = '';

  Future<({int status, String text})> send(
    String method,
    String path, {
    Object? body,
    String? raw,
  }) async {
    final request = await client.open(method, '127.0.0.1', port, path);
    request.headers
      ..set('x-requested-with', 'iam-dashboard')
      ..set('cookie', cookie);
    final text = raw ?? (body == null ? null : jsonEncode(body));
    if (text != null) request.add(utf8.encode(text));
    final response = await request.close();
    for (final received in response.cookies) {
      cookie = '${received.name}=${received.value}';
    }
    return (
      status: response.statusCode,
      text: await utf8.decodeStream(response),
    );
  }

  /// Waits for the line that starts with [text].
  Future<String> printed(String text) async {
    while (!output.any((line) => line.startsWith(text))) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return output.firstWhere((line) => line.startsWith(text));
  }

  Future<int> stop([ProcessSignal signal = ProcessSignal.sigterm]) {
    _process.kill(signal);
    return _process.exitCode.timeout(const Duration(seconds: 20));
  }
}

void main() {
  test('setup, publish, read, stop, and start again', () async {
    final folder = tempFolder();
    final settings = {'IAM_DATA_DIR': '${folder.path}/data'};
    var program = await Program.start(settings);
    final code = (await program.printed('Setup code: ')).split(': ').last;

    Future<dynamic> ok(String method, String path, [Object? body]) async {
      final answer = await program.send(method, path, body: body);
      expect(answer.status, inInclusiveRange(200, 204), reason: answer.text);
      return jsonDecode(answer.text);
    }

    // A refusal arrives even when the body behind it is large.
    final noLogin = await program.send(
      'POST',
      '$shopProduction/import?mode=replace&draftRev=1',
      raw: 'x' * 4 * 1024 * 1024,
    );
    expect(noLogin.status, 401);

    await ok('POST', '/api/setup', {
      'token': code,
      'username': username,
      'password': password,
    });
    await ok('POST', '/api/apps', {
      'slug': 'shop',
      'name': 'Shop',
      'envs': [
        {'slug': 'production', 'name': 'Production'},
      ],
    });
    final draftRev = (await ok('GET', '$shopProduction/draft'))['draftRev'];
    for (final (path, megabytes) in [
      ('/import?mode=replace&draftRev=$draftRev', 30),
      ('/draft/messages', 6),
    ]) {
      final large = await program.send(
        'POST',
        '$shopProduction$path',
        raw: 'x' * megabytes * 1024 * 1024,
      );
      expect(large.status, 413, reason: path);
    }
    await ok('POST', '$shopProduction/draft/messages', {
      'json': message('hello'),
    });
    await ok('POST', '$shopProduction/publish', {
      'draftRev': draftRev + 1,
      'publishedNumber': null,
      'note': '',
    });
    final published = await program.send('GET', readProduction);
    expect(jsonDecode(published.text)['messages'], hasLength(1));
    expect((await program.send('GET', '/%ff')).status, 400);
    expect(program.errors, isEmpty);
    expect((await program.send('GET', '/')).text, contains('IAM_WEB_DIR'));

    // A second server would go on sending messages from its own memory.
    final second = await Program.launch(['serve'], settings);
    expect(
      await utf8.decodeStream(second.stderr),
      contains('already running with the data folder'),
    );
    expect(await second.exitCode, 1);

    final backup = '${folder.path}/copy.db';
    final backedUp = await Program.launch(['backup', backup], settings);
    expect(await backedUp.exitCode, 0);
    expect(File(backup).lengthSync(), greaterThan(0));
    final again = await Program.launch(['backup', backup], settings);
    expect(await utf8.decodeStream(again.stderr), contains('already exists'));
    expect(await again.exitCode, 1);
    if (!Platform.isWindows) {
      int mode(String path) => FileStat.statSync(path).mode & 0x1FF;
      expect(mode('${folder.path}/data'), 0x1C0); // 0700
      for (final file in [
        backup,
        ...Directory('${folder.path}/data').listSync().map((f) => f.path),
      ]) {
        expect(mode(file), 0x180, reason: file); // 0600
      }
    }

    final healthy = await Program.launch(
      ['healthcheck'],
      {...settings, 'IAM_PORT': '${program.port}'},
    );
    expect(await healthy.exitCode, 0);

    // Checking a password takes a moment, so this request is still open when
    // the signal arrives.
    final open = program.send(
      'POST',
      '/api/login',
      body: {'username': username, 'password': password},
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final stopped = program.stop();
    expect((await open).status, 200);
    expect(await stopped, 0);
    expect(File('${folder.path}/data/dashboard.db-wal').existsSync(), isFalse);

    final port = program.port;
    final unhealthy = await Program.launch(
      ['healthcheck'],
      {...settings, 'IAM_PORT': '$port'},
    );
    expect(await unhealthy.exitCode, 1);

    // A crash leaves the lock file, but not the lock.
    program = await Program.start(settings);
    await program.stop(ProcessSignal.sigkill);
    expect(File('${folder.path}/data/dashboard.lock').existsSync(), isTrue);
    program = await Program.start(settings);

    // A reset works on a server that runs.
    await ok('POST', '/api/login', {
      'username': username,
      'password': password,
    });
    const next = 'a new long password';
    final reset = await Program.launch(['reset-password', username], settings);
    reset.stdin.writeln(next);
    await reset.stdin.close();
    expect(await reset.exitCode, 0);
    expect((await program.send('GET', '/api/apps')).status, 401);
    await ok('POST', '/api/login', {'username': username, 'password': next});
    expect(await program.stop(), 0);

    program = await Program.start(settings);
    expect((await program.send('GET', readProduction)).text, published.text);
    expect(program.output.join(), isNot(contains('Setup code')));
    await ok('POST', '/api/login', {'username': username, 'password': next});
    expect(await program.stop(), 0);
  });

  test('a taken port leaves the database as it was', () async {
    final folder = tempFolder();
    final path = '${folder.path}/dashboard.db';
    openDatabase(path, steps: migrations.take(1).toList()).close();
    final taken = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(taken.close);
    final process = await Program.launch(
      ['serve'],
      {'IAM_DATA_DIR': folder.path, 'IAM_PORT': '${taken.port}'},
    );
    expect(await utf8.decodeStream(process.stderr), contains('Cannot listen'));
    expect(await process.exitCode, 1);
    expect(folder.listSync(), hasLength(1));
    final db = openDatabase(path, steps: migrations.take(1).toList());
    addTearDown(db.close);
    expect(db.userVersion, 1);
  });

  test('warns when the login cookie is not protected', () async {
    final program = await Program.start({
      'IAM_DATA_DIR': '${tempFolder().path}/data',
      'IAM_TRUST_PROXY': 'true',
    });
    await program.printed('Setup code: ');
    expect(await program.stop(), 0);
    expect(program.output.join('\n'), contains('not marked Secure'));
  });

  test('refuses to start with one plain line', () async {
    for (final (args, settings, text, code) in [
      (['serve'], {'IAM_PORT': 'x'}, 'IAM_PORT must be', 1),
      (['backup', 'x.db'], {'IAM_DATA_DIR': '/none'}, 'no database', 1),
      (['serv'], <String, String>{}, 'Usage:', 64),
    ]) {
      final process = await Program.launch(args, settings);
      final error = await utf8.decodeStream(process.stderr);
      expect(error, contains(text));
      expect(error, isNot(contains('#0')));
      expect(await process.exitCode, code);
    }
  });
}
