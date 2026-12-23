import 'package:iam_dashboard_server/src/auth.dart';
import 'package:iam_dashboard_server/src/database.dart';
import 'package:iam_dashboard_server/src/http.dart';
import 'package:iam_dashboard_server/src/passwords.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('setup', () {
    Map<String, String> body(String? code, {String secret = password}) => {
      'token': code ?? '',
      'username': username,
      'password': secret,
    };

    test('needs the code, works once, and logs in', () async {
      final dashboard = TestDashboard(withAccount: false);
      final code = dashboard.auth.setupCode;
      expect((await dashboard.get('/api/session')).json, {
        'setupRequired': true,
        'user': null,
        'version': '0.1.0',
      });

      final wrong = await dashboard.send(
        'POST',
        '/api/setup',
        body: body('wrong'),
      );
      expect((wrong.status, wrong.code), (401, 'wrong_setup_token'));
      final weak = await dashboard.send(
        'POST',
        '/api/setup',
        body: body(code, secret: 'too short'),
      );
      expect((weak.status, weak.code), (422, 'invalid'));
      expect(weak.json['error']['issues'][0]['path'], 'password');

      final done = await dashboard.ok('POST', '/api/setup', body(code));
      expect(done['setupRequired'], isFalse);
      expect(done['user'], {'username': username});
      expect((await dashboard.get('/api/apps')).status, 200);
      expect(dashboard.auth.setupCode, isNull);

      final again = await dashboard.send(
        'POST',
        '/api/setup',
        body: body(code),
      );
      expect((again.status, again.code), (409, 'setup_done'));
      dashboard.restart();
      expect(dashboard.auth.setupCode, isNull);
      expect((await dashboard.logIn()).status, 200);
    });

    test('two at the same moment make one account', () async {
      final dashboard = TestDashboard(withAccount: false);
      final code = dashboard.auth.setupCode;
      final answers = await Future.wait([
        for (var i = 0; i < 2; i++)
          dashboard.send('POST', '/api/setup', body: body(code)),
      ]);
      expect(answers.map((a) => a.status), unorderedEquals([200, 409]));
      expect(dashboard.db.select('SELECT 1 FROM users'), hasLength(1));
    });

    test('wrong codes from elsewhere do not block the right one', () async {
      final dashboard = TestDashboard(withAccount: false);
      for (var i = 0; i < 35; i++) {
        final wrong = await dashboard.send(
          'POST',
          '/api/setup',
          body: body('wrong'),
          ip: '198.51.100.$i',
        );
        expect(wrong.status, 401);
      }
      await dashboard.ok('POST', '/api/setup', body(dashboard.auth.setupCode));
    });

    test('limits wrong codes', () async {
      final dashboard = TestDashboard(withAccount: false);
      for (var i = 0; i < 5; i++) {
        await dashboard.send('POST', '/api/setup', body: body('wrong'));
      }
      final blocked = await dashboard.send(
        'POST',
        '/api/setup',
        body: body(dashboard.auth.setupCode),
      );
      expect(blocked.status, 429);
    });
  });

  group('login', () {
    test('sets a safe cookie, and the database never holds it', () async {
      final dashboard = TestDashboard();
      final answer = await dashboard.logIn();
      expect(answer.status, 200);
      expect(answer.json['user'], {'username': username});
      expect(
        answer.headers['set-cookie'],
        matches(
          RegExp(
            r'^iam_session=[\w-]{43}; Path=/; Max-Age=604800; HttpOnly; '
            r'SameSite=Strict$',
          ),
        ),
      );
      expect(answer.headers['cache-control'], 'no-store');
      final value = dashboard.cookie!.split('=').last;
      final stored = dashboard.db.select('SELECT * FROM sessions').single;
      expect('${stored.values}', isNot(contains(value)));
    });

    test('behind HTTPS the cookie is Secure and bound to the host', () async {
      final dashboard = TestDashboard(
        settings: {'IAM_PUBLIC_URL': 'https://iam.example.com'},
      );
      final answer = await dashboard.logIn();
      expect(answer.headers['set-cookie'], startsWith('__Host-iam_session='));
      expect(answer.headers['set-cookie'], endsWith('; Secure'));
      expect((await dashboard.get('/api/apps')).status, 200);
    });

    test('a wrong name and a wrong password look the same', () async {
      final dashboard = TestDashboard();
      final name = await dashboard.logIn(name: 'nobody');
      final secret = await dashboard.logIn(secret: 'not the password');
      expect((name.status, name.code), (401, 'wrong_credentials'));
      expect(name.text, secret.text);
      expect((await dashboard.get('/api/apps')).status, 401);
    });

    test('ends after the set number of days and is then deleted', () async {
      final dashboard = TestDashboard(settings: {'IAM_SESSION_DAYS': '2'});
      await dashboard.logIn();
      dashboard.time = dashboard.time.add(const Duration(hours: 47));
      expect((await dashboard.get('/api/apps')).status, 200);
      dashboard.time = dashboard.time.add(const Duration(hours: 1));
      expect((await dashboard.get('/api/apps')).status, 401);
      await dashboard.logIn();
      expect(dashboard.db.select('SELECT 1 FROM sessions'), hasLength(1));
    });

    test('logout ends the session on the server', () async {
      final dashboard = TestDashboard();
      await dashboard.logIn();
      final cookie = dashboard.cookie;
      final out = await dashboard.send('POST', '/api/logout');
      expect(out.status, 204);
      expect(out.headers['set-cookie'], contains('Max-Age=0'));
      dashboard.cookie = cookie;
      expect((await dashboard.get('/api/apps')).status, 401);
    });
  });

  group('login limits', () {
    test('5 failures per address, also when sent together', () async {
      final dashboard = TestDashboard();
      final answers = await Future.wait([
        for (var i = 0; i < 12; i++)
          dashboard.logIn(secret: 'wrong password $i'),
      ]);
      expect(answers.where((a) => a.status == 401), hasLength(5));
      final blocked = answers.lastWhere((a) => a.status == 429);
      expect(blocked.code, 'too_many_attempts');
      expect(
        int.parse(blocked.headers['retry-after']!),
        inInclusiveRange(1, 901),
      );
      expect((await dashboard.logIn()).status, 429);
      expect((await dashboard.logIn(ip: '192.0.2.2')).status, 200);
      dashboard.time = dashboard.time.add(const Duration(minutes: 15));
      expect((await dashboard.logIn()).status, 200);
    });

    Future<void> failFromEverywhere(TestDashboard dashboard) async {
      for (var i = 0; i < 30; i++) {
        final answer = await dashboard.logIn(
          name: i.isEven ? 'sam' : 'SAM',
          secret: 'wrong',
          ip: '198.51.100.$i',
        );
        expect(answer.status, 401);
      }
    }

    test('30 failures per username from many addresses', () async {
      final dashboard = TestDashboard();
      await failFromEverywhere(dashboard);
      // Being refused is not a wrong attempt of the address itself.
      for (var i = 0; i < 8; i++) {
        final refused = await dashboard.logIn(ip: '192.0.2.99');
        expect(refused.status, 429);
        expect(int.parse(refused.headers['retry-after']!), greaterThan(60));
      }
      dashboard.time = dashboard.time.add(const Duration(minutes: 15));
      expect((await dashboard.logIn(ip: '192.0.2.99')).status, 200);
    });

    test('nobody can lock out an address that logged in before', () async {
      final dashboard = TestDashboard();
      expect((await dashboard.logIn()).status, 200);
      await failFromEverywhere(dashboard);
      expect((await dashboard.logIn(ip: '192.0.2.99')).status, 429);
      expect((await dashboard.logIn()).status, 200);
      // A password change in a session works from any address.
      final changed = await dashboard.send(
        'POST',
        '/api/password',
        body: {'current': password, 'next': 'another long one'},
        ip: '192.0.2.98',
      );
      expect(changed.status, 204);
      // The limit per address stays.
      for (var i = 0; i < 5; i++) {
        expect((await dashboard.logIn(secret: 'wrong')).status, 401);
      }
      expect((await dashboard.logIn(secret: 'wrong')).status, 429);
    });

    test('one address cannot fill the password queue', () async {
      final dashboard = TestDashboard();
      final flood = [
        for (var i = 0; i < 40; i++)
          dashboard.logIn(name: 'user$i', ip: '2001:db8::$i'),
      ];
      final owner = dashboard.logIn(ip: '192.0.2.99');
      expect((await owner).status, 200);
      final answers = await Future.wait(flood);
      expect(answers.where((a) => a.status == 401), hasLength(5));
    });

    test('a flood from many addresses does not stop a known one', () async {
      final dashboard = TestDashboard();
      expect((await dashboard.logIn()).status, 200);
      final flood = [
        for (var i = 0; i < 40; i++)
          dashboard.logIn(name: 'user$i', ip: '198.51.100.$i'),
      ];
      expect((await dashboard.logIn()).status, 200);
      final answers = await Future.wait(flood);
      expect(answers.map((a) => a.status).toSet(), {401, 429});
    });

    test('a name no account can have is not counted', () async {
      final dashboard = TestDashboard();
      for (var i = 0; i < 8; i++) {
        final answer = await dashboard.logIn(name: 'n' * 65);
        expect((answer.status, answer.code), (401, 'wrong_credentials'));
      }
      expect((await dashboard.logIn()).status, 200);
    });

    test('a login or setup request may only be small', () async {
      final dashboard = TestDashboard();
      for (final path in ['/api/login', '/api/setup']) {
        final answer = await dashboard.send('POST', path, raw: ' ' * 17000);
        expect((answer.status, answer.code), (413, 'too_large'));
        expect(answer.text, contains('16 KB'));
      }
    });

    test('good logins do not count', () async {
      final dashboard = TestDashboard();
      for (var i = 0; i < 8; i++) {
        expect((await dashboard.logIn()).status, 200);
      }
    });

    test('X-Forwarded-For counts only behind a trusted proxy', () async {
      Future<int> sixth(TestDashboard dashboard) async {
        late Answer answer;
        for (var i = 0; i < 6; i++) {
          answer = await dashboard.logIn(
            secret: 'wrong',
            headers: {'x-forwarded-for': '203.0.113.9, 198.51.100.$i'},
          );
        }
        return answer.status;
      }

      expect(await sixth(TestDashboard()), 429);
      final trusting = TestDashboard(settings: {'IAM_TRUST_PROXY': 'true'});
      expect(await sixth(trusting), 401);
      // Everything before the last entry is the client's own claim.
      for (var i = 0; i < 5; i++) {
        await trusting.logIn(
          secret: 'wrong',
          headers: {'x-forwarded-for': '203.0.113.$i, 198.51.100.77'},
        );
      }
      final blocked = await trusting.logIn(
        headers: {'x-forwarded-for': '203.0.113.200, 198.51.100.77'},
      );
      expect(blocked.status, 429);
    });

    test('counts visitors, not the ways to write an address', () {
      for (final same in [
        ['203.0.113.9', '203.0.113.9:50001', '::ffff:203.0.113.9'],
        ['[::ffff:203.0.113.9]:443', '203.0.113.9'],
        ['2001:db8::1', '2001:DB8::ffff:1', '[2001:db8::2]:443'],
        ['2001:db8::1', '[2001:db8::2]', '2001:db8:0:0:ffff::'],
      ]) {
        expect(same.map(addressKey).toSet(), hasLength(1), reason: '$same');
        expect(addressKey(same.first), isNotNull);
      }
      expect(
        {
          '203.0.113.9', '203.0.113.10', '2001:db8::1', '2001:db8:0:1::1', //
          '::1', '0.0.0.0',
        }.map(addressKey).toSet(),
        hasLength(6),
      );
      for (final text in ['', 'unknown', '_hidden', '203.0.113', 'a:1', '[]']) {
        expect(addressKey(text), isNull, reason: text);
      }
    });

    test('a proxy that writes no address counts as one visitor', () async {
      final trusting = TestDashboard(settings: {'IAM_TRUST_PROXY': 'true'});
      late Answer answer;
      for (var i = 0; i < 6; i++) {
        answer = await trusting.logIn(
          secret: 'wrong',
          headers: {'x-forwarded-for': 'unknown$i'},
        );
      }
      expect(answer.status, 429);
    });

    test('forgets what is too old to count', () {
      var now = DateTime.utc(2026);
      final limiter = AttemptLimiter(3, () => now);
      for (var i = 0; i < 50; i++) {
        limiter.take('address $i');
      }
      expect(limiter.length, 50);
      now = now.add(const Duration(minutes: 15));
      limiter.take('sam');
      expect(limiter.length, 1);
    });

    test('memory stays bounded, and the key in use stays counted', () {
      final limiter = AttemptLimiter(3, () => DateTime.utc(2026));
      for (var i = 0; i < 27000; i++) {
        limiter.take('address $i');
        if (i % 9000 == 0) limiter.take('sam');
      }
      expect(() => limiter.take('sam'), throwsA(isA<ApiError>()));
    });
  });

  group('password change', () {
    test('needs the current one and ends other sessions', () async {
      final dashboard = TestDashboard();
      await dashboard.logIn();
      final other = dashboard.cookie;
      await dashboard.logIn();
      Future<Answer> change(String current, String next) => dashboard.send(
        'POST',
        '/api/password',
        body: {'current': current, 'next': next},
      );
      expect((await change('wrong', 'another long one')).status, 401);
      expect((await change(password, 'short')).status, 422);
      expect((await change(password, 'another long one')).status, 204);
      expect((await dashboard.get('/api/apps')).status, 200);
      dashboard.cookie = other;
      expect((await dashboard.get('/api/apps')).status, 401);
      expect((await dashboard.logIn()).status, 401);
      expect((await dashboard.logIn(secret: 'another long one')).status, 200);
    });

    test('reset-password ends all sessions', () async {
      final dashboard = TestDashboard();
      await dashboard.logIn();
      final db = openDatabase(dashboard.config.databasePath);
      addTearDown(db.close);
      final hash = hashPassword('a fresh password');
      expect(resetPassword(db, 'nobody', hash), isFalse);
      expect(resetPassword(db, username, hash), isTrue);
      expect((await dashboard.get('/api/apps')).status, 401);
      expect((await dashboard.logIn(secret: 'a fresh password')).status, 200);
    });
  });
}
