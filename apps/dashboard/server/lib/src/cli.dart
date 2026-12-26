import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'auth.dart';
import 'config.dart';
import 'database.dart';
import 'http.dart';
import 'passwords.dart';
import 'permissions.dart';
import 'remote_config/remote_config.dart';
import 'server.dart';

const _usage = '''
Usage:
  iam_dashboard [serve]                    Run the server
  iam_dashboard backup <file>              Write a safe copy of the database
  iam_dashboard reset-password <username>  Read a new password from standard
                                           input and end that user's sessions
  iam_dashboard healthcheck                Exit code 0 when the server is healthy
''';

/// Runs one command and returns the exit code.
Future<int> run(List<String> args) async {
  keepNewFilesPrivate();
  try {
    switch (args) {
      case ['help' || '--help' || '-h']:
        stdout.write(_usage);
      case [] || ['serve']:
        await _serve(Config.load(Platform.environment));
      case ['backup', final file]:
        final config = Config.load(Platform.environment);
        copyDatabase(_existingDatabase(config), file);
        stdout.writeln('Saved a copy of the database to $file.');
      case ['reset-password', final username]:
        _resetPassword(Config.load(Platform.environment), username);
      case ['healthcheck']:
        return await _isHealthy(Config.load(Platform.environment)) ? 0 : 1;
      default:
        stderr.write(_usage);
        return 64;
    }
    return 0;
  } on CommandError catch (error) {
    stderr.writeln('iam_dashboard: ${error.message}');
  } on SqliteException catch (error) {
    stderr.writeln('iam_dashboard: ${describeError(error)}');
  } on FileSystemException catch (error) {
    stderr.writeln(
      'iam_dashboard: ${error.message}: ${error.path} '
      '(${error.osError?.message})',
    );
  }
  return 1;
}

Future<void> _serve(Config config) async {
  // The database comes last: when the port is taken or another server runs, it
  // must stay as it is.
  final port = await RunningServer.openPort(config);
  final lock = lockDataFolder(config.dataDir);
  final db = openDatabase(config.databasePath);
  final remoteConfig = RemoteConfigClient(
    keysDir: Directory(config.firebaseKeysDir),
  );
  try {
    final auth = Auth(db, sessionDays: config.sessionDays);
    final server = RunningServer(
      port,
      dashboardHandler(
        config: config,
        db: db,
        auth: auth,
        remoteConfig: remoteConfig,
      ),
    );
    // Before anything is printed, because others wait for these lines.
    final stopped = _stopSignal();
    final host = config.host.contains(':') ? '[${config.host}]' : config.host;
    stdout.writeln('Listening on http://$host:${server.port}');
    if (!config.isLoopback && !config.isSecure) {
      stdout.writeln(
        'Warning: passwords travel unprotected. Put the dashboard behind '
        'HTTPS and set IAM_PUBLIC_URL to its https:// address.',
      );
    } else if (config.trustProxy && !config.isSecure) {
      stdout.writeln(
        'Warning: the login cookie is not marked Secure. Set IAM_PUBLIC_URL to '
        'the https:// address people open.',
      );
    }
    final setupCode = auth.setupCode;
    if (setupCode != null) {
      stdout.writeln(
        'There is no account yet. Open the dashboard and make the first one '
        'with this code.\n'
        'Setup code: $setupCode',
      );
    }
    await stopped;
    await server.stop();
  } finally {
    remoteConfig.close();
    db.close();
    lock.closeSync();
  }
}

Future<void> _stopSignal() async {
  final stop = Completer<void>();
  final signals = [
    ProcessSignal.sigint,
    // Windows has no SIGTERM to listen for.
    if (!Platform.isWindows) ProcessSignal.sigterm,
  ];
  final subscriptions = [
    for (final signal in signals)
      signal.watch().listen((_) {
        if (!stop.isCompleted) stop.complete();
      }),
  ];
  await stop.future;
  for (final subscription in subscriptions) {
    unawaited(subscription.cancel());
  }
}

String _existingDatabase(Config config) {
  final path = config.databasePath;
  if (File(path).existsSync()) return path;
  throw CommandError('There is no database at $path. Check IAM_DATA_DIR.');
}

void _resetPassword(Config config, String username) {
  final path = _existingDatabase(config);
  if (stdin.hasTerminal) {
    stdout.write('New password for $username: ');
    stdin.echoMode = false;
  }
  final String? password;
  try {
    password = stdin.readLineSync(encoding: utf8);
  } finally {
    if (stdin.hasTerminal) {
      stdin.echoMode = true;
      stdout.writeln();
    }
  }
  try {
    checkPassword('password', password ?? '');
  } on ApiError catch (error) {
    throw CommandError(error.message);
  }
  final hash = hashPassword(password!);
  final db = openDatabase(path);
  try {
    if (!resetPassword(db, username, hash)) {
      throw CommandError('There is no user named $username.');
    }
  } finally {
    db.close();
  }
  stdout.writeln('The password is changed, and $username is logged out.');
}

Future<bool> _isHealthy(Config config) async {
  final host = switch (config.host) {
    '0.0.0.0' => '127.0.0.1',
    '::' => '::1',
    final host => host,
  };
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final request = await client.getUrl(
      Uri(scheme: 'http', host: host, port: config.port, path: '/healthz'),
    );
    final response = await request.close().timeout(const Duration(seconds: 5));
    return response.statusCode == 200;
  } on Exception {
    return false;
  } finally {
    client.close(force: true);
  }
}
