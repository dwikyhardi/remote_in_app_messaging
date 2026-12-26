import 'dart:io';

import 'package:path/path.dart' as p;

/// Stops a command with one plain line instead of a stack trace.
class CommandError implements Exception {
  const CommandError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The settings in `docs/api.md`.
class Config {
  const Config({
    required this.host,
    required this.port,
    required this.dataDir,
    required this.webDir,
    required this.publicUrl,
    required this.trustProxy,
    required this.sessionDays,
    required this.firebaseKeysDir,
  });

  factory Config.load(Map<String, String> environment) {
    final file = environment['IAM_CONFIG_FILE'] ?? '';
    final fromFile = file.isEmpty
        ? const <String, String>{}
        : _readConfigFile(file);

    String? setting(String name) {
      for (final source in [environment, fromFile]) {
        final value = source[name]?.trim() ?? '';
        if (value.isNotEmpty) return value;
      }
      return null;
    }

    int number(String name, int fallback, int min, int max) {
      final text = setting(name);
      if (text == null) return fallback;
      final value = int.tryParse(text);
      if (value == null || value < min || value > max) {
        throw CommandError('$name must be a number from $min to $max.');
      }
      return value;
    }

    final dataDir = setting('IAM_DATA_DIR') ?? './data';
    return Config(
      host: setting('IAM_HOST') ?? '127.0.0.1',
      port: number('IAM_PORT', 8080, 0, 65535),
      dataDir: dataDir,
      webDir:
          setting('IAM_WEB_DIR') ??
          p.join(p.dirname(Platform.resolvedExecutable), '..', 'web'),
      publicUrl: _publicUrl(setting('IAM_PUBLIC_URL')),
      trustProxy: switch (setting('IAM_TRUST_PROXY')) {
        null || 'false' => false,
        'true' => true,
        _ => throw const CommandError('IAM_TRUST_PROXY must be true or false.'),
      },
      sessionDays: number('IAM_SESSION_DAYS', 7, 1, 365),
      firebaseKeysDir:
          setting('IAM_FIREBASE_KEYS_DIR') ?? p.join(dataDir, 'firebase-keys'),
    );
  }

  final String host;
  final int port;
  final String dataDir;
  final String webDir;

  /// Only scheme, host and port, or null when not set.
  final Uri? publicUrl;
  final bool trustProxy;
  final int sessionDays;
  final String firebaseKeysDir;

  String get databasePath => p.join(dataDir, 'dashboard.db');

  bool get isSecure => publicUrl?.scheme == 'https';

  bool get isLoopback =>
      host == 'localhost' ||
      (InternetAddress.tryParse(host)?.isLoopback ?? false);

  static Uri? _publicUrl(String? text) {
    if (text == null) return null;
    final url = Uri.tryParse(text);
    if (url == null ||
        !const ['http', 'https'].contains(url.scheme) ||
        url.host.isEmpty ||
        !const ['', '/'].contains(url.path) ||
        url.hasQuery ||
        url.hasFragment ||
        url.userInfo.isNotEmpty) {
      throw const CommandError(
        'IAM_PUBLIC_URL must look like https://iam.example.com, without a '
        'path.',
      );
    }
    return url;
  }

  static Map<String, String> _readConfigFile(String path) {
    final List<String> lines;
    try {
      lines = File(path).readAsLinesSync();
    } on FileSystemException {
      throw CommandError('Cannot read the config file $path.');
    }
    final settings = <String, String>{};
    for (final (index, raw) in lines.indexed) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final equals = line.indexOf('=');
      if (equals < 1) {
        throw CommandError('$path line ${index + 1} must look like KEY=value.');
      }
      settings[line.substring(0, equals).trim()] = _unquoted(
        line.substring(equals + 1).trim(),
      );
    }
    return settings;
  }

  static String _unquoted(String value) {
    for (final quote in const ['"', "'"]) {
      if (value.length > 1 &&
          value.startsWith(quote) &&
          value.endsWith(quote)) {
        return value.substring(1, value.length - 1);
      }
    }
    return value;
  }
}
