import 'dart:convert';
import 'dart:io';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:test/test.dart';

/// A message without any problem, with the values at the given paths replaced.
Map<String, dynamic> message([Map<String, Object?> changes = const {}]) {
  final result = jsonDecode('''
{
  "id": "summer_sale",
  "trigger": {"type": "on_launch"},
  "frequency": {"maxImpressions": 3},
  "variants": [
    {
      "weight": 1,
      "content": {
        "title": "Summer sale",
        "primaryCta": {"label": "Open", "action": "deep_link", "url": "/sale"}
      }
    }
  ]
}''') as Map<String, dynamic>;
  for (final MapEntry(key: path, :value) in changes.entries) {
    final steps = RegExp(r'\w+').allMatches(path).map((m) => m[0]!).toList();
    dynamic parent = result;
    for (final step in steps.take(steps.length - 1)) {
      parent = parent is List
          ? parent[int.parse(step)]
          : (parent as Map)[step] ??= <String, dynamic>{};
    }
    if (parent is List) {
      parent[int.parse(steps.last)] = value;
    } else {
      (parent as Map)[steps.last] = value;
    }
  }
  return result;
}

/// Issues as `code path`.
List<String> found(Object? message) => [
  for (final issue in checkMessage(message)) '${issue.code} ${issue.path}',
];

const content = 'variants.0.content';
const c = 'variants[0].content';

void main() {
  test('a good message has no issues', () {
    expect(found(message()), isEmpty);
  });

  test("the package's example file has no issues", () {
    final file = File(
      '../../../packages/remote_in_app_messaging/example/assets/'
      'remote_messages.json',
    );
    final document = jsonDecode(file.readAsStringSync()) as Map;
    final issues = checkMessages(document['messages'] as List);
    expect(issues.map((issue) => issue.toJson()), isEmpty);
  });

  group('errors', () {
    final cases = <String, (Object?, String)>{
      'not an object': ('text', 'not_an_object '),
      'null': (null, 'not_an_object '),
      'no id': (message({'id': null}), 'id_missing id'),
      'empty id': (message({'id': ''}), 'id_missing id'),
      'id is a number': (message({'id': 5}), 'wrong_type id'),
      'bool as text': (message({'enabled': 'yes'}), 'wrong_type enabled'),
      'unknown layout': (message({'layout': 'popup'}), 'unknown_value layout'),
      'layout is a number': (message({'layout': 1}), 'unknown_value layout'),
      'bad date': (message({'startAt': 'soon'}), 'date_invalid startAt'),
      'empty date': (message({'endAt': ''}), 'date_invalid endAt'),
      'date is a number': (message({'endAt': 5}), 'wrong_type endAt'),
      'number as text': (
        message({'frequency.maxImpressions': '3'}),
        'wrong_type frequency.maxImpressions',
      ),
      'endless number': (
        message({'variants.0.weight': double.infinity}),
        'wrong_type variants[0].weight',
      ),
      'list item': (
        message({
          'targeting.roles': ['admin', 5],
        }),
        'wrong_type targeting.roles[1]',
      ),
      'null list item': (
        message({
          'targeting.roles': [null],
        }),
        'wrong_type targeting.roles[0]',
      ),
      'variants is an object': (
        message({'variants': <String, Object?>{}}),
        'wrong_type variants',
      ),
      'null variant': (
        message({
          'variants': [null],
        }),
        'wrong_type variants[0]',
      ),
      'event params is a list': (
        message({'trigger.eventParamsMatch': <Object?>[]}),
        'wrong_type trigger.eventParamsMatch',
      ),
      'deep style field': (
        message({'$content.style.titleStyle.fontWeight': 'heavy'}),
        'unknown_value $c.style.titleStyle.fontWeight',
      ),
      'color is a number': (
        message({'$content.textColor': 5}),
        'wrong_type $c.textColor',
      ),
    };
    for (final MapEntry(key: name, value: (message, expected))
        in cases.entries) {
      test(name, () {
        final issues = checkMessage(message);
        expect(found(message), [expected]);
        expect(issues.single.level, IssueLevel.error);
      });
    }

    test('null is fine for every field but id', () {
      expect(
        found({
          'id': 'x',
          for (final name in messageFields.fields.keys)
            if (name != 'id') name: null,
        }),
        ['variants_missing variants'],
      );
    });

    test('all errors are reported, and warnings wait until they are gone', () {
      final broken = message({'layout': 'popup', 'enabled': 1, 'variants': []});
      expect(found(broken), ['wrong_type enabled', 'unknown_value layout']);
    });
  });

  group('warnings', () {
    final fullscreen = {'layout': 'fullscreen', 'showCloseButton': false};
    final cases = <String, (Map<String, Object?>, List<String>)>{
      // When it shows.
      'end before start': (
        {'startAt': '2026-02-01T00:00:00Z', 'endAt': '2026-01-01T00:00:00Z'},
        ['end_before_start endAt'],
      ),
      'end before start, counting the offsets': (
        {
          'startAt': '2026-01-01T00:00:00Z',
          'endAt': '2026-01-01T06:00:00+07:00',
        },
        ['end_before_start endAt'],
      ),
      'end in the past is an ended message, not a mistake': (
        {'endAt': '2001-01-01T00:00:00Z'},
        [],
      ),
      'dates without a time zone': (
        {'startAt': '2026-01-01', 'endAt': '2026-01-02T10:00:00'},
        ['time_zone_missing startAt', 'time_zone_missing endAt'],
      ),
      'a day that does not exist': (
        {'startAt': '2026-02-30T00:00:00Z'},
        ['date_rolls_over startAt'],
      ),
      'leap day': ({'startAt': '2028-02-29T00:00:00Z'}, []),
      'route without path': (
        {'trigger.type': 'on_route', 'trigger.routePath': ''},
        ['route_missing trigger.routePath'],
      ),
      'event without name': (
        {'trigger.type': 'on_event'},
        ['event_missing trigger.eventName'],
      ),
      'route path on another trigger': (
        {'trigger.type': null, 'trigger.routePath': '/home'},
        ['no_effect trigger.routePath'],
      ),
      'event settings on another trigger': (
        {
          'trigger.eventName': 'paid',
          'trigger.eventParamsMatch': {'a': 1},
        },
        ['no_effect trigger.eventName', 'no_effect trigger.eventParamsMatch'],
      ),
      'event params that cannot match': (
        {
          'trigger.type': 'on_event',
          'trigger.eventName': 'paid',
          'trigger.eventParamsMatch': {
            'ok': 'text',
            'none': null,
            'list': <Object?>[],
            'object': <String, Object?>{},
          },
        },
        [
          'event_param_never_matches trigger.eventParamsMatch.list',
          'event_param_never_matches trigger.eventParamsMatch.object',
        ],
      ),
      'negative delay': (
        {'trigger.delayMs': -5},
        ['delay_negative trigger.delayMs'],
      ),
      'fractional delay': (
        {'trigger.delayMs': 1.5},
        ['number_cut trigger.delayMs'],
      ),
      'a whole number written with a point': ({'trigger.delayMs': 1.0}, []),

      // How often it shows.
      'limit of 0': (
        {'frequency.maxImpressions': 0},
        ['never_shows frequency.maxImpressions'],
      ),
      'limit cut to 0': (
        {'frequency.maxImpressions': 0.9},
        [
          'number_cut frequency.maxImpressions',
          'never_shows frequency.maxImpressions',
        ],
      ),
      'no limit with a button': (
        {'frequency': null},
        ['no_limit frequency.maxImpressions'],
      ),
      'no limit, closing ends it': (
        {'frequency': null, '$content.primaryCta': null},
        [],
      ),
      'no limit, closing allows a retry': (
        {
          'frequency': {'dismissBehavior': 'allow_retry'},
          '$content.primaryCta': null,
        },
        ['no_limit frequency.maxImpressions'],
      ),

      // Who sees it.
      'unknown platforms': (
        {
          'targeting.platforms': ['android', 'iOS', 'web'],
        },
        [
          'platform_unknown targeting.platforms[1]',
          'platform_unknown targeting.platforms[2]',
        ],
      ),
      'versions that are not numbers with dots': (
        {
          'targeting.minAppVersion': 'v1.2',
          'targeting.maxAppVersion': '2.0.0-beta',
        },
        [
          'version_format targeting.minAppVersion',
          'version_format targeting.maxAppVersion',
        ],
      ),
      'empty version means no limit': (
        {'targeting.minAppVersion': '', 'targeting.maxAppVersion': '1.0'},
        [],
      ),
      'versions the wrong way round': (
        {
          'targeting.minAppVersion': '1.10',
          'targeting.maxAppVersion': '1.9.9',
        },
        ['min_above_max targeting.minAppVersion'],
      ),
      'same version twice': (
        {'targeting.minAppVersion': '1.2', 'targeting.maxAppVersion': '1.2.0'},
        [],
      ),
      'allowed and blocked': (
        {
          'targeting.allowUserIds': ['u1', 'u2'],
          'targeting.denyUserIds': ['u3', 'u2'],
          'targeting.organizations': ['acme'],
          'targeting.excludeOrganizations': ['acme'],
        },
        [
          'allowed_and_blocked targeting.denyUserIds[1]',
          'allowed_and_blocked targeting.excludeOrganizations[0]',
        ],
      ),
      'rules without an oldest version': (
        {
          'targeting.rules': [
            {
              'attribute': 'plan',
              'values': ['gold'],
            },
          ],
        },
        ['rules_need_version targeting.rules'],
      ),
      'rules that work': (
        {
          'targeting.minAppVersion': '2.0.0',
          'targeting.rules': [
            {
              'attribute': 'plan',
              'op': 'none_of',
              'values': ['gold', 'silver'],
            },
            {
              'attribute': 'points',
              'op': 'at_least',
              'values': ['-2.5'],
            },
            {'attribute': 'birthday', 'op': 'is_set'},
          ],
        },
        [],
      ),
      'rules that are not finished': (
        {
          'targeting.minAppVersion': '2.0.0',
          'targeting.rules': [
            <String, Object?>{},
            {'attribute': 'plan', 'op': 'none_of', 'values': <Object?>[]},
            {'attribute': 'points', 'op': 'at_most'},
            {
              'attribute': 'points',
              'op': 'at_least',
              'values': ['many'],
            },
          ],
        },
        [
          'attribute_missing targeting.rules[0].attribute',
          'values_missing targeting.rules[0].values',
          'values_missing targeting.rules[1].values',
          'number_needed targeting.rules[2].values',
          'number_needed targeting.rules[3].values',
        ],
      ),
      'values a rule ignores': (
        {
          'targeting.minAppVersion': '2.0.0',
          'targeting.rules': [
            {
              'attribute': 'plan',
              'op': 'is_not_set',
              'values': ['gold'],
            },
            {
              'attribute': 'points',
              'op': 'at_most',
              'values': ['5', '9'],
            },
          ],
        },
        [
          'no_effect targeting.rules[0].values',
          'no_effect targeting.rules[1].values',
        ],
      ),

      // Variants.
      'no variants': ({'variants': null}, ['variants_missing variants']),
      'empty variants': (
        {'variants': <Object?>[]},
        ['variants_missing variants'],
      ),
      'no variant can be picked': (
        {'variants.0.weight': 0},
        ['never_shows variants'],
      ),
      'one variant is never picked': (
        {
          'variants': [
            {
              'content': {'title': 'Seen'},
            },
            {
              'weight': -1,
              'content': {'title': 'Unseen'},
            },
          ],
        },
        ['variant_never_picked variants[1].weight'],
      ),
      'weight cut to 0': (
        {'variants.0.weight': 0.5},
        ['number_cut variants[0].weight', 'never_shows variants'],
      ),
      'nothing to show': ({content: null}, ['content_empty $c']),
      'only an image': (
        {
          content: {'imageUrl': 'assets/a.png'},
        },
        [],
      ),

      // Buttons.
      'button without address': (
        {'$content.primaryCta.url': ''},
        ['url_missing $c.primaryCta.url'],
      ),
      'button without label': (
        {'$content.primaryCta.label': ' '},
        ['label_missing $c.primaryCta.label'],
      ),
      'address that is never opened': (
        {'$content.primaryCta.action': null},
        ['no_effect $c.primaryCta.url'],
      ),
      'external address with https': (
        {
          '$content.primaryCta.action': 'external_url',
          '$content.primaryCta.url': 'HTTPS://example.com',
        },
        [],
      ),
      'disabled button': (
        {'$content.primaryCta.style.enabled': false},
        ['button_disabled $c.primaryCta.style.enabled'],
      ),
      'button disabled by the shared style': (
        {'$content.style.primaryCtaStyle.enabled': false},
        ['button_disabled $c.style.primaryCtaStyle.enabled'],
      ),
      'own style replaces the shared one whole': (
        {
          '$content.primaryCta.style.foregroundColor': '#FFFFFF',
          '$content.style.primaryCtaStyle.enabled': false,
        },
        ['no_effect $c.style.primaryCtaStyle'],
      ),
      'button size': ({'$content.primaryCta.style.minimumSize.height': 60}, []),
      'button size replaced by the content style': (
        {
          '$content.primaryCta.style.minimumSize.height': 60,
          '$content.style.ctaMinimumSize.height': 50,
        },
        ['no_effect $c.primaryCta.style.minimumSize'],
      ),
      'button size equal to the content style': (
        {
          '$content.primaryCta.style.minimumSize.height': 60,
          '$content.style.ctaMinimumSize.height': 60,
        },
        [],
      ),
      'button corners replaced by the content style': (
        {
          '$content.primaryCta.style.borderRadius.all': 4,
          '$content.style.ctaBorderRadius.all': 8,
        },
        ['no_effect $c.primaryCta.style.borderRadius'],
      ),
      'button corners': ({'$content.primaryCta.style.borderRadius.all': 4}, []),
      'second button has no background': (
        {
          '$content.secondaryCta': {
            'label': 'Later',
            'style': {
              'backgroundColor': '#000000',
              'elevation': 2,
              'iconAlignment': 'end',
            },
          },
        },
        [
          'no_effect $c.secondaryCta.style.backgroundColor',
          'no_effect $c.secondaryCta.style.elevation',
          'no_effect $c.secondaryCta.style.iconAlignment',
        ],
      ),

      // A full screen nobody can leave.
      'full screen without exit': (
        {...fullscreen, '$content.primaryCta': null},
        ['no_way_to_close $c'],
      ),
      'full screen without exit in one variant': (
        {
          'layout': 'fullscreen',
          '$content.primaryCta': null,
          '$content.style.showCloseButton': false,
        },
        ['no_way_to_close $c'],
      ),
      'full screen with only a disabled button': (
        {...fullscreen, '$content.primaryCta.style.enabled': false},
        [
          'button_disabled $c.primaryCta.style.enabled',
          'no_way_to_close $c',
        ],
      ),
      'full screen with a button that leads nowhere': (
        {...fullscreen, '$content.primaryCta.url': null},
        ['url_missing $c.primaryCta.url', 'no_clear_way_to_close $c'],
      ),
      'full screen with a working button': (fullscreen, []),
      'full screen with a close button': (
        {'layout': 'fullscreen', '$content.primaryCta': null},
        [],
      ),
      'a modal can be closed by tapping next to it': (
        {'showCloseButton': false, '$content.primaryCta': null},
        [],
      ),

      // Images.
      'image-only without image': (
        {'layout': 'image_only_modal'},
        ['image_missing $c.imageUrl'],
      ),
      'image-only ignores the rest': (
        {
          'layout': 'image_only_modal',
          content: {
            'title': 'Only for analytics',
            'body': 'Hidden',
            'imageUrl': 'https://example.com/a.png',
            'primaryCta': {
              'action': 'deep_link',
              'url': '/sale',
              'style': {'enabled': false},
            },
            'secondaryCta': {'label': 'Hidden'},
            'style': {'imageWidth': 100, 'textAlign': 'left'},
          },
        },
        ['no_effect $c'],
      ),
      'video as image': (
        {'$content.imageUrl': 'https://example.com/a.WEBM?x=1'},
        ['image_is_video $c.imageUrl'],
      ),
      'svg address with more behind it': (
        {'$content.imageUrl': 'https://example.com/a.svg?v=2'},
        ['svg_not_recognized $c.imageUrl'],
      ),
      'svg': ({'$content.imageUrl': 'https://example.com/a.SVG'}, []),

      // Looks.
      'bad colors': (
        {
          '$content.textColor': 'red',
          '$content.backgroundColor': '#FFF',
          '$content.style.backgroundColor': '112233',
          '$content.style.titleStyle.color': '#80112233',
          '$content.style.bodyStyle.color': '',
        },
        ['color_invalid $c.backgroundColor', 'color_invalid $c.textColor'],
      ),
      'button colors without a button': (
        {
          '$content.primaryCta': null,
          '$content.backgroundColor': '#000000',
          '$content.textColor': '#000000',
        },
        ['no_effect $c.backgroundColor', 'no_effect $c.textColor'],
      ),
      'close button off for one variant': (
        {'$content.style.showCloseButton': false},
        [],
      ),
      'close button on for one variant of a message without it': (
        {'showCloseButton': false, '$content.style.showCloseButton': true},
        ['no_effect $c.style.showCloseButton'],
      ),
      'close button not in a corner': (
        {'$content.style.closeButtonAlignment.named': 'center_left'},
        ['close_button_corner $c.style.closeButtonAlignment.named'],
      ),
      'image width': (
        {'$content.style.imageWidth': 100},
        ['no_effect $c.style.imageWidth'],
      ),
      'alignment on a modal': (
        {'$content.style.crossAxisAlignment': 'baseline'},
        ['no_effect $c.style.crossAxisAlignment'],
      ),
      'center on a modal': (
        {'$content.style.crossAxisAlignment': 'center'},
        [],
      ),
      'baseline elsewhere': (
        {
          'layout': 'bottom_sheet',
          '$content.style.crossAxisAlignment': 'baseline',
        },
        ['baseline_breaks $c.style.crossAxisAlignment'],
      ),
      'negative size': (
        {
          '$content.style.padding.all': -1,
          '$content.style.titleStyle.letterSpacing': -1,
        },
        ['number_negative $c.style.padding.all'],
      ),
      'settings that rule each other out': (
        {
          '$content.style.padding': {'vertical': 0, 'top': 4},
          '$content.style.imageBorderRadius': {'all': 4, 'topLeft': 8},
          '$content.style.closeButtonAlignment': {'named': 'top_left', 'x': 1},
        },
        [
          'no_effect $c.style.padding.top',
          'no_effect $c.style.imageBorderRadius.topLeft',
          'no_effect $c.style.closeButtonAlignment.x',
        ],
      ),
      'nearly right name': (
        {'start_at': '2026-01-01', 'notes': 'Ours', '$content.imageURL': 'x'},
        ['field_misspelled $c.imageURL', 'field_misspelled start_at'],
      ),
    };
    for (final MapEntry(key: name, value: (changes, expected))
        in cases.entries) {
      test(name, () {
        final issues = checkMessage(message(changes));
        expect(found(message(changes)), expected);
        for (final issue in issues) {
          expect(issue.level, IssueLevel.warning);
          expect(issue.message, matches(RegExp(r'[.?]$')));
        }
      });
    }
  });

  group('addresses apps refuse', () {
    const url = '$content.primaryCta.url';
    final refused = <String, (Map<String, Object?>, String)>{
      'web button without https': (
        {'$content.primaryCta.action': 'external_url', url: 'example.com'},
        'url_not_web $c.primaryCta.url',
      ),
      'web button with a mail address': (
        {'$content.primaryCta.action': 'external_url', url: 'mailto:a@b.c'},
        'url_not_web $c.primaryCta.url',
      ),
      'web button that runs code, said once': (
        {
          '$content.primaryCta.action': 'external_url',
          url: 'javascript:alert(1)',
        },
        'url_not_web $c.primaryCta.url',
      ),
      for (final address in [
        'javascript:alert(1)',
        'JavaScript:alert(1)',
        ' java\tscript:alert(1)',
        '\njavascript:alert(1)',
        '\u0000javascript:alert(1)',
        'java\r\nscript:alert(1)',
        'data:text/html,<b>hi</b>',
        'VBScript:msgbox(1)',
        'file:///etc/passwd',
      ])
        'in-app link ${jsonEncode(address)}': (
          {url: address},
          'unsafe_address $c.primaryCta.url',
        ),
      for (final address in ['data:image/png;base64,AAAA', 'FILE:/a.svg'])
        'image ${jsonEncode(address)}': (
          {'$content.imageUrl': address},
          'unsafe_address $c.imageUrl',
        ),
    };
    for (final MapEntry(key: name, value: (changes, expected))
        in refused.entries) {
      test(name, () {
        final issues = checkMessage(message(changes));
        expect(found(message(changes)), [expected]);
        expect(issues.single.level, IssueLevel.error);
        expect(issues.single.message, matches(RegExp(r'\.$')));
      });
    }

    for (final (action, address) in [
      ('deep_link', '/sale'),
      ('deep_link', 'myapp://sale'),
      ('deep_link', 'javascript-tips'),
      ('deep_link', '/help?topic=javascript:alert(1)'),
      ('external_url', 'https://example.com/data:x'),
    ]) {
      test('$action ${jsonEncode(address)} is fine', () {
        expect(
          found(
            message({'$content.primaryCta.action': action, url: address}),
          ),
          isEmpty,
        );
      });
    }

    test('warnings wait until a refused address is fixed', () {
      final changes = {
        url: 'javascript:alert(1)',
        'endAt': '2026-01-02T10:00:00',
      };
      expect(found(message(changes)), ['unsafe_address $c.primaryCta.url']);
      changes[url] = '/sale';
      expect(found(message(changes)), ['time_zone_missing endAt']);
    });
  });

  test('checkMessages adds the place in the list and finds ids used twice', () {
    final issues = checkMessages([
      message(),
      'text',
      message({'enabled': 1}),
      message({'id': 'other'}),
    ]);
    expect(
      [for (final i in issues) '${i.level.name} ${i.code} ${i.path}'],
      [
        'error not_an_object messages[1]',
        'error wrong_type messages[2].enabled',
        'error duplicate_id messages[2].id',
      ],
    );
  });

  test('issues survive JSON', () {
    final issue = checkMessage(message({'layout': 'popup'})).single;
    final copy = Issue.fromJson(
      jsonDecode(jsonEncode(issue)) as Map<String, dynamic>,
    );
    expect(copy.toJson(), issue.toJson());
  });
}
