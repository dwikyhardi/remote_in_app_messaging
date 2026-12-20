import 'dart:io';

import 'package:iam_dashboard_server/src/api.dart';
import 'package:iam_dashboard_server/src/config.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('has the documented defaults', () {
    final config = Config.load(const {'IAM_PUBLIC_URL': ''});
    expect(config.host, '127.0.0.1');
    expect(config.port, 8080);
    expect(config.databasePath, './data/dashboard.db');
    expect(config.firebaseKeysDir, './data/firebase-keys');
    expect(config.publicUrl, isNull);
    expect(config.trustProxy, isFalse);
    expect(config.sessionDays, 7);
    expect(config.isLoopback, isTrue);
    expect(config.isSecure, isFalse);
  });

  test('environment variables win over the config file', () {
    final file = File('${tempFolder().path}/settings')
      ..writeAsStringSync(
        '# A comment\n\nIAM_PORT=9000\r\nIAM_HOST = 0.0.0.0\n'
        'IAM_PUBLIC_URL=https://iam.example.com\n',
      );
    final config = Config.load({
      'IAM_CONFIG_FILE': file.path,
      'IAM_PORT': '9001',
    });
    expect(config.port, 9001);
    expect(config.host, '0.0.0.0');
    expect(config.isLoopback, isFalse);
    expect(config.isSecure, isTrue);
  });

  test('takes one pair of quotes off a value in the config file', () {
    final file = File('${tempFolder().path}/settings')
      ..writeAsStringSync(
        'IAM_DATA_DIR="my data"\nIAM_WEB_DIR= \'web\' \n'
        'IAM_FIREBASE_KEYS_DIR="a\'\nIAM_HOST=""\n',
      );
    final config = Config.load({'IAM_CONFIG_FILE': file.path});
    expect(config.dataDir, 'my data');
    expect(config.webDir, 'web');
    expect(config.firebaseKeysDir, '"a\'');
    expect(config.host, '127.0.0.1');
  });

  test('refuses bad settings and names them', () {
    final broken = File('${tempFolder().path}/settings')
      ..writeAsStringSync('IAM_PORT=1\nnonsense\n');
    for (final (settings, named) in [
      ({'IAM_PORT': 'eighty'}, 'IAM_PORT'),
      ({'IAM_PORT': '70000'}, 'IAM_PORT'),
      ({'IAM_SESSION_DAYS': '0'}, 'IAM_SESSION_DAYS'),
      ({'IAM_TRUST_PROXY': 'yes'}, 'IAM_TRUST_PROXY'),
      ({'IAM_PUBLIC_URL': 'iam.example.com'}, 'IAM_PUBLIC_URL'),
      ({'IAM_PUBLIC_URL': 'https://example.com/iam'}, 'IAM_PUBLIC_URL'),
      ({'IAM_CONFIG_FILE': '/does/not/exist'}, '/does/not/exist'),
      ({'IAM_CONFIG_FILE': broken.path}, 'line 2'),
    ]) {
      expect(
        () => Config.load(settings),
        throwsA(
          isA<CommandError>().having((e) => e.message, 'text', contains(named)),
        ),
        reason: '$settings',
      );
    }
  });

  test('the reported version is the one in pubspec.yaml', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: $serverVersion\n'),
    );
  });
}
