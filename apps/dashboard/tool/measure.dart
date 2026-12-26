// Starts dist/bin/iam_dashboard with an empty data folder and prints how much
// memory, processor time and time per read it needs. macOS and Linux.
//
// Build first with tool/build.sh, then: dart tool/measure.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _reads = 2000;
const _idle = Duration(seconds: 20);

Future<void> main() async {
  final dist = Platform.script.resolve('../dist/').toFilePath();
  final data = Directory.systemTemp.createTempSync('iam-measure-');
  final server = await Process.start(
    '${dist}bin/iam_dashboard',
    const ['serve'],
    environment: {
      'IAM_HOST': '127.0.0.1',
      'IAM_PORT': '0',
      'IAM_DATA_DIR': data.path,
      'IAM_WEB_DIR': '${dist}web',
      'IAM_CONFIG_FILE': '',
      'IAM_PUBLIC_URL': '',
    },
  );
  final client = HttpClient();
  try {
    final (base, setupCode) = await _started(server)
        .timeout(const Duration(seconds: 15));
    final health = await client.getUrl(base.resolve('/healthz'));
    _expect((await health.close()).statusCode, 200, 'healthz');
    await Future<void>.delayed(const Duration(seconds: 2));
    print('Memory after start:         ${await _memory(server.pid)}');

    final address = await _publish(client, base, setupCode);
    print('Memory after first publish: ${await _memory(server.pid)}');

    final times = <int>[];
    var bytes = 0;
    for (var i = 0; i < _reads; i++) {
      final clock = Stopwatch()..start();
      final response = await (await client.getUrl(address)).close();
      bytes = 0;
      await for (final chunk in response) {
        bytes += chunk.length;
      }
      times.add(clock.elapsedMicroseconds);
      _expect(response.statusCode, 200, 'read');
    }
    print('Memory after $_reads reads:   ${await _memory(server.pid)}');
    times.sort();
    String milliseconds(int index) => (times[index] / 1000).toStringAsFixed(2);
    print(
      'One read of $bytes bytes:    ${milliseconds(_reads ~/ 2)} ms (median), '
      '${milliseconds(_reads * 99 ~/ 100)} ms (99 of 100 are faster)',
    );

    final before = await _processorTime(server.pid);
    await Future<void>.delayed(_idle);
    final used = await _processorTime(server.pid) - before;
    final percent = 100 * used.inMicroseconds / _idle.inMicroseconds;
    print(
      'Processor while idle:       ${used.inMilliseconds} ms in '
      '${_idle.inSeconds} s (${percent.toStringAsFixed(2)}% of one core)',
    );

    final clock = Stopwatch()..start();
    server.kill();
    final exitCode = await server.exitCode;
    print(
      'Stop:                       ${clock.elapsedMilliseconds} ms, '
      'exit code $exitCode',
    );
  } finally {
    client.close(force: true);
    server.kill(ProcessSignal.sigkill);
    await server.exitCode;
    data.deleteSync(recursive: true);
  }
}

/// Reads the address and the setup code from what the server prints.
Future<(Uri, String)> _started(Process server) {
  final result = Completer<(Uri, String)>();
  Uri? base;
  server.stderr.transform(utf8.decoder).listen(stderr.write);
  server.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(
        (line) {
          if (line.startsWith('Listening on ')) {
            base = Uri.parse(line.substring('Listening on '.length));
          } else if (line.startsWith('Setup code: ')) {
            result.complete((base!, line.substring('Setup code: '.length)));
          }
        },
        onDone: () {
          if (!result.isCompleted) {
            result.completeError('The server stopped before it was ready.');
          }
        },
      );
  return result.future;
}

/// Makes an account and publishes ten messages. Returns the read address.
Future<Uri> _publish(HttpClient client, Uri base, String setupCode) async {
  String? cookie;
  Future<Map<String, Object?>> send(
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = await client.openUrl(method, base.resolve(path));
    request.headers
      ..contentType = ContentType.json
      ..set('X-Requested-With', 'iam-dashboard');
    if (cookie != null) request.headers.set('Cookie', cookie!);
    if (body != null) request.write(jsonEncode(body));
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (response.statusCode >= 300) {
      throw StateError('$method $path: ${response.statusCode} $text');
    }
    cookie ??= response.headers.value('set-cookie')?.split(';').first;
    return jsonDecode(text) as Map<String, Object?>;
  }

  await send('POST', '/api/setup', {
    'token': setupCode,
    'username': 'measure',
    'password': 'only-for-measuring',
  });
  await send('POST', '/api/apps', {
    'slug': 'shop',
    'name': 'Shop',
    'envs': [
      {'slug': 'production', 'name': 'Production'},
    ],
  });
  const env = '/api/apps/shop/envs/production';
  final empty = await send('GET', '$env/draft');
  final rev = empty['draftRev'];
  final draft = await send('POST', '$env/import?mode=replace&draftRev=$rev', {
    'version': 1,
    'messages': [
      for (var i = 0; i < 10; i++)
        {
          'id': 'message-$i',
          'enabled': true,
          'layout': 'modal',
          'trigger': {'type': 'on_route', 'routePath': '/page-$i'},
          'variants': [
            {
              'weight': 1,
              'content': {
                'title': 'Message $i',
                'body': 'A made-up message, long enough to look like one.',
                'imageUrl': 'https://example.com/image-$i.png',
                'primaryCta': {'label': 'OK', 'action': 'close'},
              },
            },
          ],
        },
    ],
  });
  await send('POST', '$env/publish', {
    'draftRev': draft['draftRev'],
    'publishedNumber': null,
    'note': '',
  });
  return base.resolve('/v1/shop/production/messages.json');
}

Future<String> _memory(int pid) async {
  final kibibytes = int.parse(
    await _output('ps', ['-o', 'rss=', '-p', '$pid']),
  );
  return '${(kibibytes * 1024 / 1e6).toStringAsFixed(1)} MB';
}

Future<Duration> _processorTime(int pid) async {
  if (Platform.isLinux) {
    // ps only counts whole seconds here.
    final stat = File('/proc/$pid/stat').readAsStringSync();
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    final ticks = int.parse(fields[11]) + int.parse(fields[12]);
    final perSecond = int.parse(await _output('getconf', ['CLK_TCK']));
    return Duration(microseconds: ticks * 1000000 ~/ perSecond);
  }
  // Such as 0:01.25 or 1:02:03.
  final text = await _output('ps', ['-o', 'time=', '-p', '$pid']);
  final seconds = text
      .split(':')
      .fold(0.0, (total, part) => total * 60 + double.parse(part));
  return Duration(microseconds: (seconds * 1000000).round());
}

Future<String> _output(String program, List<String> arguments) async {
  final result = await Process.run(program, arguments);
  return (result.stdout as String).trim();
}

void _expect(int actual, int wanted, String what) {
  if (actual != wanted) throw StateError('$what answered $actual.');
}
