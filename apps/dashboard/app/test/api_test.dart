import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iam_dashboard_app/address.dart';
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_app/format.dart';
import 'package:iam_dashboard_app/messages.dart';
import 'package:iam_dashboard_app/widgets.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

Api _api(http.Response Function(http.Request request) answer) => Api(
  MockClient((request) async => answer(request)),
  Uri.parse('https://iam.example.com/#/shop'),
);

Matcher _throwsApi(String code, Object message) => throwsA(
  isA<ApiException>()
      .having((e) => e.code, 'code', code)
      .having((e) => '$e', 'toString()', message),
);

void main() {
  group('Api', () {
    test('turns an error answer into its plain message', () async {
      final api = _api(
        (_) => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'error': {
                'code': 'invalid',
                'message': 'Größe fehlt.',
                'issues': [
                  {
                    'level': 'error',
                    'code': 'missing_id',
                    'path': 'messages[0].id',
                    'message': 'A message needs a text "id".',
                  },
                ],
              },
            }),
          ),
          422,
        ),
      );
      await expectLater(api.apps, _throwsApi('invalid', 'Größe fehlt.'));
      await expectLater(
        api.apps,
        throwsA(
          isA<ApiException>().having(
            (e) => e.issues.single.path,
            'path',
            'messages[0].id',
          ),
        ),
      );
    });

    test('explains answers that are not from the server', () async {
      await expectLater(
        _api((_) => http.Response('<h1>Bad gateway</h1>', 502)).apps,
        _throwsApi('bad_answer', contains('502')),
      );
      await expectLater(
        _api((_) => http.Response('<h1>Hotel Wi-Fi</h1>', 200)).apps,
        _throwsApi('bad_answer', contains('Reload')),
      );
      await expectLater(
        _api((_) => throw http.ClientException('refused')).apps,
        _throwsApi('offline', contains('cannot be reached')),
      );
    });

    test('tells when the login is gone, but not for a wrong password', () {
      http.Response refuse(String code) => http.Response(
        '{"error":{"code":"$code","message":"No."}}',
        401,
      );
      var calls = 0;
      final gone = _api((_) => refuse('login_required'))
        ..onLoginRequired = () => calls++;
      final wrong = _api((_) => refuse('wrong_credentials'))
        ..onLoginRequired = () => calls++;
      return expectLater(wrong.apps, _throwsApi('wrong_credentials', 'No.'))
          .then((_) => expect(calls, 0))
          .then(
            (_) => expectLater(gone.apps, _throwsApi('login_required', 'No.')),
          )
          .then((_) => expect(calls, 1));
    });

    test('sends the header, encodes ids and keeps the text of an import', () {
      final requests = <http.Request>[];
      final env = _api((request) {
        requests.add(request);
        return http.Response(
          request.url.path.endsWith('import')
              ? '{"draftRev":2,"settings":null,"messages":[],"published":null}'
              : '{}',
          200,
        );
      }).env('shop', 'production');
      const text = '{"messages": [],\n "big": 12345678901234567890, "x": 1.0}';
      return Future.wait([
        env.saveMessage('50%/a?b#c d', 3, {'id': 'x'}),
        env.import(text, replace: true, draftRev: 1),
      ]).then((_) {
        expect(
          requests.map((r) => r.headers['X-Requested-With']).toSet(),
          {'iam-dashboard'},
        );
        expect(
          '${requests[0].url}',
          'https://iam.example.com/api/apps/shop/envs/production/draft/'
              'messages/50%25%2Fa%3Fb%23c%20d',
        );
        expect(requests[1].body, text);
        expect(
          requests[1].url.queryParameters,
          {'mode': 'replace', 'draftRev': '1'},
        );
      });
    });
  });

  test('an id no address can hold is refused before anything is sent', () {
    var requests = 0;
    final env = _api((_) {
      requests++;
      return http.Response('{}', 200);
    }).env('shop', 'production');
    return Future.wait([
      for (final id in ['.', '..']) ...[
        expectLater(
          env.saveMessage(id, 1, {'id': 'x'}),
          _throwsApi('invalid', contains('"$id"')),
        ),
        expectLater(
          env.deleteMessage(id, 1),
          _throwsApi('invalid', contains('"$id"')),
        ),
      ],
    ]).then((_) => expect(requests, 0));
  });

  group('Address', () {
    test('survives a round trip', () {
      for (final address in const [
        Address.home,
        Address('shop', 'production', 'messages'),
        Address('shop', 'production', 'messages', 'a/b ?#%ü'),
        Address('shop', 'production', 'messages', 'new'),
        Address('shop', 'production', 'messages', '.'),
        Address('shop', 'production', 'messages', '..'),
        Address('shop', 'production', 'new'),
        Address('shop', 'production', 'new', 'fullscreen'),
        Address('shop', 'production', 'history', '12'),
        Address('shop', 'production', 'settings'),
      ]) {
        expect(Address.parse(Uri.parse('${address.uri}')), address);
      }
    });

    test('opens the closest page for anything else', () {
      Address parse(String text) => Address.parse(Uri.parse(text));
      expect(parse('/login'), Address.home);
      expect(parse('/setup'), Address.home);
      expect(parse('/%FF/production'), Address.home);
      expect(parse('/shop/production').page, 'messages');
      expect(parse('/shop/production/nothing').page, 'messages');
      expect(
        parse('/shop/production/history/x'),
        const Address('shop', 'production', 'history'),
      );
    });
  });

  group('messages', () {
    test('a new message of every layout loads in apps', () {
      for (final layout in layoutNames.keys) {
        final errors = checkMessage(
          newMessage(layout, 'x'),
        ).where((issue) => issue.level == IssueLevel.error);
        expect(errors, isEmpty, reason: layout);
      }
    });

    test('helpers survive broken messages', () {
      for (final broken in <Json>[
        {},
        {'variants': 'x', 'trigger': 3, 'layout': []},
        {
          'variants': [
            null,
            {'content': []},
            {
              'content': {'title': 3},
            },
          ],
        },
      ]) {
        expect(titleOf(broken), '');
        triggerOf(broken);
        expect(
          (MessageFilter()..text = 'a').fits(broken, MessageStatus.draft),
          isFalse,
        );
      }
    });

    test('fields left out count as their default', () {
      for (final plain in <Json>[
        {},
        {'layout': null, 'trigger': null},
        {'trigger': <String, Object?>{}},
        {
          'trigger': {'type': null},
        },
      ]) {
        final filter = MessageFilter()
          ..layout = 'modal'
          ..trigger = 'on_launch';
        expect(
          filter.fits(plain, MessageStatus.draft),
          isTrue,
          reason: '$plain',
        );
      }
      final filter = MessageFilter()..layout = 'modal';
      expect(filter.fits({'layout': []}, MessageStatus.draft), isFalse);
      expect(triggerOf({'trigger': 3}), isNull);
    });

    test('finds a free id', () {
      expect(freeId('a', {}), 'a');
      expect(freeId('a', {'a', 'a-2'}), 'a-3');
    });
  });

  test('words for dates and short names', () {
    expect(formatOffset(const Duration(hours: 7)), 'UTC+7');
    expect(formatOffset(const Duration(hours: -3, minutes: -30)), 'UTC-3:30');
    expect(formatOffset(Duration.zero), 'UTC');
    expect(
      formatMessageDate('2026-12-20T14:05:00'),
      '20 Dec 2026, 14:05 (time zone of each phone)',
    );
    expect(formatMessageDate('2026-12-20T14:05:00Z'), contains('(UTC'));
    expect(formatMessageDate('soon'), isNull);
    expect(formatNumber(1234567), '1,234,567');
    expect(slugOf('  My Shop! (EU) '), 'my-shop-eu');
  });
}
