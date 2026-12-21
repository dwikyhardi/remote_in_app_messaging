import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_flutter/rules/audience.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

const launch = IamTriggerContext.launch();
const person = IamUserContext(
  userId: 'user-1',
  platform: 'android',
  env: 'production',
  appVersion: '1.2.0',
);
final now = DateTime.utc(2026, 6);

Map<String, dynamic> message(
  String id, [
  Map<String, dynamic> more = const {},
]) => {
  'id': id,
  'variants': [
    {
      'content': {'title': 'Title of $id'},
    },
  ],
  ...more,
};

Future<AudienceAnswer> check(
  List<Map<String, dynamic>> messages, {
  IamTriggerContext happened = launch,
  IamUserContext person = person,
  DateTime? at,
  Map<String, IamMessageState> history = const {},
}) => checkAudience(
  messages: messages,
  happened: happened,
  person: person,
  now: at ?? now,
  history: history,
);

Future<List<String>> reasonsFor(
  Map<String, dynamic> rules, {
  IamTriggerContext happened = launch,
  IamUserContext person = person,
  Map<String, IamMessageState> history = const {},
}) async {
  final answer = await check(
    [message('x', rules)],
    happened: happened,
    person: person,
    history: history,
  );
  return answer.messages.single.reasons;
}

T oneOf<T>(Random random, List<T> values) =>
    values[random.nextInt(values.length)];

List<T> someOf<T>(Random random, List<T> values) => [
  for (final value in values)
    if (random.nextInt(3) == 0) value,
];

Map<String, dynamic> randomMessage(Random random, int number) {
  final type = oneOf(random, [
    'on_launch',
    'on_launch',
    'on_route',
    'on_event',
  ]);
  bool rarely() => random.nextInt(8) == 0;
  return {
    'id': rarely() ? 'message-0' : 'message-$number',
    if (rarely()) 'enabled': false,
    if (rarely()) 'startAt': '2026-07-01T00:00:00Z',
    if (rarely())
      'endAt': oneOf(random, ['2026-06-01T00:00:00Z', '2026-05-01']),
    if (random.nextInt(30) == 0) 'layout': 'unknown',
    // No variant here has an image, so this layout never shows.
    if (random.nextInt(10) == 0) 'layout': 'image_only_modal',
    'trigger': {
      'type': type,
      if (type == 'on_route')
        'routePath': oneOf(random, ['/home', '/sale', '']),
      if (type == 'on_event') 'eventName': oneOf(random, ['paid', 'opened']),
      if (type == 'on_event' && random.nextBool())
        'eventParamsMatch': {
          'plan': oneOf(random, ['gold', null, 3, true]),
          if (rarely()) 'list': <Object?>[],
        },
    },
    'targeting': {
      if (rarely()) 'platforms': ['ios'],
      if (rarely()) 'envs': ['production', 'staging'],
      if (rarely()) 'minAppVersion': oneOf(random, ['1.2', '2.0.0', 'v3']),
      if (rarely()) 'maxAppVersion': '1.9',
      if (rarely()) 'organizations': ['north'],
      if (rarely()) 'excludeOrganizations': ['north', 'south'],
      if (rarely()) 'roles': someOf(random, ['admin', 'editor', 'viewer']),
      if (rarely()) 'allowUserIds': someOf(random, ['user-1', 'user-2']),
      if (rarely()) 'denyUserIds': someOf(random, ['user-1', 'user-2']),
      if (random.nextInt(16) == 0)
        'rules': [
          for (var i = random.nextInt(3); i > 0; i--)
            {
              'attribute': oneOf(random, ['plan', 'points', '']),
              'op': oneOf(random, [
                'any_of',
                'none_of',
                'at_least',
                'at_most',
                'is_set',
                'is_not_set',
              ]),
              'values': someOf(random, ['gold', '10', '99.5']),
            },
        ],
    },
    'frequency': {
      if (random.nextBool()) 'maxImpressions': random.nextInt(4),
      if (random.nextBool()) 'dismissBehavior': 'allow_retry',
    },
    'variants': [
      for (
        var i = random.nextInt(8) == 0 ? 0 : 1 + random.nextInt(3);
        i > 0;
        i--
      )
        {
          'weight': oneOf(random, [1, 1, 5, 50, 0]),
          'content': {'title': 'Variant $i'},
        },
    ],
  };
}

void main() {
  test('always agrees with one real evaluation of the whole list', () async {
    final random = Random(7);
    var shows = 0;
    var later = 0;
    const rounds = 1500;
    for (var round = 0; round < rounds; round++) {
      final messages = [
        for (var i = 0; i < 6; i++) randomMessage(random, i),
      ];
      final happened = oneOf(random, [
        launch,
        const IamTriggerContext.route('/home'),
        const IamTriggerContext.route(''),
        IamTriggerContext.event(
          oneOf(random, ['paid', 'other']),
          params: {
            if (random.nextBool())
              'plan': oneOf<Object?>(random, ['gold', null, 3, true]),
          },
        ),
      ]);
      final person = IamUserContext(
        userId: oneOf(random, ['user-1', 'user-2', 'user-3', '']),
        platform: oneOf(random, ['android', 'ios', '']),
        env: oneOf(random, ['production', 'development']),
        appVersion: oneOf(random, ['1.2.0', '2.1', '0.2.0', '3.0.0-beta']),
        organizationId: oneOf(random, [null, 'north', 'south']),
        roles: someOf(random, ['admin', 'editor']),
        attributes: {
          'plan': oneOf<Object?>(random, ['gold', '', null, true]),
          if (random.nextBool())
            'points': oneOf<Object?>(random, [
              10,
              99.5,
              '10',
              <Object?>[],
              [5, 200],
            ]),
        },
      );
      final history = {
        for (var i = 0; i < 6; i++)
          if (random.nextInt(3) == 0)
            'message-$i': IamMessageState(
              impressions: random.nextInt(4),
              dismissed: random.nextInt(3) == 0,
            ),
      };
      bool isRemembered(String? id) =>
          (history[id] ?? const IamMessageState()) != const IamMessageState();

      final read = const InAppMessagesParser().parse(
        jsonEncode({'messages': messages}),
      );
      final store = InMemoryIamStateStore();
      for (final MapEntry(:key, :value) in history.entries) {
        // A real phone also remembers which variant it showed.
        final count = read
            .where((m) => m.id == key && m.variants.isNotEmpty)
            .map((m) => m.variants.length)
            .fold(3, min);
        await store.write(
          key,
          isRemembered(key)
              ? value.copyWith(stickyVariantIndex: random.nextInt(count))
              : value,
        );
      }
      final real =
          await InAppMessagingEngine(
            stateStore: store,
            now: () => now,
          ).evaluate(
            messages: read,
            triggerCtx: happened,
            user: person,
            globallyEnabled: true,
          );

      final answer = await check(
        messages,
        happened: happened,
        person: person,
        history: history,
      );
      final reason = jsonEncode(messages);
      expect(answer.shown?.name, real?.message.id, reason: reason);
      final isKnown =
          !isRemembered(real?.message.id) || real!.message.variants.length == 1;
      expect(
        answer.variant?.index,
        isKnown ? real?.variantIndex : null,
        reason: reason,
      );
      expect(
        answer.messages.where((m) => m.fits).firstOrNull?.name,
        real?.message.id,
        reason: 'the first message that fits is the one that shows: $reason',
      );
      for (final message in answer.messages) {
        expect(message.reasons.isEmpty, message.fits, reason: reason);
      }
      if (real != null) shows++;
      if (answer.messages.where((m) => m.fits).length > 1) later++;
    }
    // Guards against a generator that only makes one kind of answer.
    expect(shows, inInclusiveRange(rounds ~/ 10, rounds * 9 ~/ 10));
    expect(later, greaterThan(rounds ~/ 30));
  });

  test('works for every sample', () async {
    final files = Directory('../samples').listSync(recursive: true);
    for (final file in files.whereType<File>()) {
      final document = jsonDecode(file.readAsStringSync());
      final list = (document is Map ? document['messages'] : document) as List;
      final messages = [...list.whereType<Map<String, dynamic>>()];
      final answer = await check(messages);
      expect(answer.messages, hasLength(messages.length));
      expect(
        answer.messages.every((m) => m.fits == m.reasons.isEmpty),
        isTrue,
        reason: file.path,
      );
    }
  });

  test('the first message that fits shows, later ones are named', () async {
    final answer = await check([
      message('off', {'enabled': false}),
      message('first', {
        'trigger': {'delayMs': 1500},
      }),
      message('second'),
    ]);
    expect(answer.shown?.name, 'first');
    expect(answer.shown?.title, 'Title of first');
    expect(answer.variant?.delay, const Duration(milliseconds: 1500));
    expect([for (final m in answer.messages) m.fits], [false, true, true]);
    expect([for (final m in answer.messages) m.shows], [false, true, false]);
  });

  test('a rule of your own says why it does not fit', () async {
    const member = IamUserContext(
      attributes: {
        'plan': 'bronze',
        'points': 50,
        'interests': ['food', 'travel'],
      },
    );
    for (final (attribute, op, values, reason) in [
      (
        'plan',
        'any_of',
        ['gold', 'silver'],
        'Only when "plan" is gold or silver; this person has bronze.',
      ),
      (
        'city',
        'any_of',
        ['north'],
        'Only when "city" is north; this person has none.',
      ),
      (
        'plan',
        'any_of',
        <String>[],
        'It asks for "plan" without naming a value, so it never shows.',
      ),
      (
        'interests',
        'none_of',
        ['food'],
        'Hidden when "interests" is food; this person has food and travel.',
      ),
      (
        'points',
        'at_least',
        ['100'],
        'Only when "points" is at least 100; this person has 50.',
      ),
      (
        'points',
        'at_most',
        ['10'],
        'Only when "points" is at most 10; this person has 50.',
      ),
      (
        'points',
        'at_least',
        ['many'],
        'It compares "points" with a number, but names none, so it never '
            'shows.',
      ),
      (
        'city',
        'is_set',
        <String>[],
        'Only when "city" has a value; this person has none.',
      ),
      (
        'plan',
        'is_not_set',
        <String>[],
        'Only when "plan" has no value; this person has bronze.',
      ),
    ]) {
      final rules = {
        'targeting': {
          'rules': [
            {'attribute': attribute, 'op': op, 'values': values},
          ],
        },
      };
      expect(await reasonsFor(rules, person: member), [reason]);
    }
  });

  test('two equal messages do not both show', () async {
    final answer = await check([message('same'), message('same')]);
    expect([for (final m in answer.messages) m.shows], [true, false]);
  });

  group('reasons', () {
    final unknownLayout = checkMessage({'id': 'x', 'layout': 'popup'});
    const event = IamTriggerContext.event(
      'paid',
      params: {'plan': 'silver', 'items': 3, 'coupon': 'SPRING'},
    );
    Map<String, dynamic> onEvent(Map<String, dynamic> params) => {
      'trigger': {
        'type': 'on_event',
        'eventName': 'paid',
        'eventParamsMatch': params,
      },
    };
    final cases = <String, (Map<String, dynamic>, List<String>)>{
      'off': ({'enabled': false}, ['It is switched off.']),
      'app version too old': (
        {
          'targeting': {'minAppVersion': '1.13.0'},
        },
        ['Only for app version 1.13.0 or newer; this person has 1.2.0.'],
      ),
      'app version too new': (
        {
          'targeting': {'maxAppVersion': '1.1'},
        },
        ['Only for app version 1.1 or older; this person has 1.2.0.'],
      ),
      'platform': (
        {
          'targeting': {
            'platforms': ['ios', 'web'],
          },
        },
        ['Only for ios or web; this person uses android.'],
      ),
      'environment': (
        {
          'targeting': {
            'envs': ['staging'],
          },
        },
        ['Only for the environment staging; this person uses production.'],
      ),
      'organization': (
        {
          'targeting': {
            'organizations': ['a', 'b', 'c'],
          },
        },
        ['Only for the organization a, b or c; this person is in none.'],
      ),
      'role': (
        {
          'targeting': {
            'roles': ['admin'],
          },
        },
        ['Only for the role admin; this person has no role.'],
      ),
      'chosen users': (
        {
          'targeting': {
            'allowUserIds': ['user-7', 'user-8'],
          },
        },
        ['Only for 2 chosen users; user-1 is not on that list.'],
      ),
      'blocked user': (
        {
          'targeting': {
            'denyUserIds': ['user-1'],
          },
        },
        ['Hidden from the user user-1.'],
      ),
      'limit of 0': (
        {
          'frequency': {'maxImpressions': 0},
        },
        ['It may show 0 times; this person has seen it 0 times.'],
      ),
      'no variants': (
        {'variants': <Object?>[]},
        ['It has no content: there are no variants.'],
      ),
      'weights of 0': (
        {
          'variants': [
            {'weight': 0},
          ],
        },
        ['None of its variants can be picked: every weight is 0 or less.'],
      ),
      'another screen': (
        {
          'trigger': {'type': 'on_route', 'routePath': '/home'},
        },
        ['Only shows when the screen /home opens.'],
      ),
      'another event': (
        {
          'trigger': {'type': 'on_event', 'eventName': 'paid'},
        },
        ['Only shows on the event paid.'],
      ),
      'a wrong type': (
        {'layout': 'popup'},
        ['Apps skip it because of "Layout": ${unknownLayout.single.message}'],
      ),
      'several at once': (
        {
          'enabled': false,
          'targeting': {
            'platforms': ['ios'],
          },
        },
        ['It is switched off.', 'Only for ios; this person uses android.'],
      ),
    };
    for (final MapEntry(key: name, value: (rules, reasons)) in cases.entries) {
      test(name, () async => expect(await reasonsFor(rules), reasons));
    }

    test('hidden organization', () async {
      expect(
        await reasonsFor(
          {
            'targeting': {
              'excludeOrganizations': ['north'],
            },
          },
          person: person.copyWith(organizationId: 'north'),
        ),
        ['Hidden from the organization north.'],
      );
    });

    test('too early and too late', () async {
      expect(
        (await reasonsFor({'startAt': '2026-07-01T00:00:00Z'})).single,
        startsWith('It has not started yet. It starts on '),
      );
      expect(
        (await reasonsFor({'endAt': '2026-05-01T12:30:00'})).single,
        'It ended on 1 May 2026, 12:30 (time zone of each phone).',
      );
    });

    test('names only the event details that differ', () async {
      expect(
        await reasonsFor(
          onEvent({
            'items': 3,
            'plan': 'gold',
            'first': true,
            'coupon': null,
            'tags': <Object?>[],
          }),
          happened: event,
        ),
        [
          'Only shows when "plan" is "gold"; this event has "silver".',
          'Only shows when "first" is true; this event has no "first".',
          'Only shows when "coupon" is empty; this event has "SPRING".',
          'It waits for a list or an object in "tags", which never matches.',
        ],
      );
    });

    test('history', () async {
      const history = {'x': IamMessageState(impressions: 3, dismissed: true)};
      expect(
        await reasonsFor({
          'frequency': {'maxImpressions': 3},
        }, history: history),
        [
          'This person closed it before, and it does not come back after that.',
          'It may show 3 times; this person has seen it 3 times.',
        ],
      );
      expect(
        await reasonsFor({
          'frequency': {'maxImpressions': 4, 'dismissBehavior': 'allow_retry'},
        }, history: history),
        isEmpty,
      );
    });
  });

  group('variant', () {
    final three = message('x', {
      'variants': [
        for (final (title, weight) in [('A', 1), ('B', 1), ('C', 0)])
          {
            'weight': weight,
            'content': {'title': title},
          },
      ],
    });

    test('is named', () async {
      final seen = <String>{};
      for (var i = 0; i < 20; i++) {
        final answer = await check([
          three,
        ], person: person.copyWith(userId: 'user-$i'));
        seen.add(answer.variant!.title);
      }
      expect(seen, {'A', 'B'});
    });
  });

  group('a variant that this person saw first', () {
    Map<String, dynamic> weights(List<int> weights) => message('x', {
      'variants': [
        for (final weight in weights)
          {
            'weight': weight,
            'content': {'title': 'Weight $weight'},
          },
      ],
    });

    test('is not named, because only the phone knows it', () async {
      for (final state in const [
        IamMessageState(impressions: 1),
        IamMessageState(dismissed: true),
      ]) {
        final messages = [
          {
            ...weights([1, 0]),
            'frequency': {'dismissBehavior': 'allow_retry'},
          },
        ];
        final variant = (await check(messages, history: {'x': state})).variant!;
        expect(variant.index, isNull);
        expect(variant.title, isEmpty);
      }
      const unseen = {'x': IamMessageState()};
      final first = await check([
        weights([1, 0]),
      ], history: unseen);
      expect(first.variant!.index, 0);
    });

    test('still shows after every weight became 0', () async {
      const history = {'x': IamMessageState(impressions: 1)};
      final messages = [
        weights([0, 0]),
      ];
      expect((await check(messages)).shown, isNull);
      expect((await check(messages, history: history)).shown?.name, 'x');
    });

    test('is the only one', () async {
      const history = {'x': IamMessageState(impressions: 1)};
      final answer = await check([
        weights([5]),
      ], history: history);
      expect(answer.variant!.index, 0);
    });
  });

  group('an "Image only" message', () {
    const url = 'https://example.com/a.png';
    Map<String, dynamic> pic(List<String?> images, [String? layout]) =>
        message('pic', {
          'layout': layout ?? 'image_only_modal',
          'variants': [
            for (final url in images)
              {
                'content': {'title': 'Pic', 'imageUrl': ?url},
              },
          ],
        });

    test('without an image leaves the turn to the next one', () async {
      for (final images in [
        [null],
        [''],
      ]) {
        final answer = await check([pic(images), message('next')]);
        expect(answer.shown?.name, 'next');
        expect(
          answer.messages.first.reasons.single,
          startsWith('It only shows an image, and it has none. Apps with'),
        );
      }
      final several = await check([
        pic([null, '']),
      ]);
      expect(
        several.messages.single.reasons.single,
        contains('and the variant for this person has none.'),
      );
    });

    test('with an image shows, and other layouts need none', () async {
      expect(
        (await check([
          pic([url]),
        ])).shown?.name,
        'pic',
      );
      expect(
        (await check([
          pic([null], 'modal'),
        ])).shown?.name,
        'pic',
      );
    });

    test('was seen with a variant that has an image', () async {
      const seen = {'pic': IamMessageState(impressions: 1)};
      final answer = await check([
        {
          ...pic([null, url]),
          'frequency': {'dismissBehavior': 'allow_retry'},
        },
      ], history: seen);
      expect(answer.shown?.name, 'pic');
      expect(answer.variant!.index, isNull);
    });
  });

  test('known values come from the messages', () {
    final known = KnownValues([
      message('a', {
        'trigger': {
          'type': 'on_event',
          'eventName': 'paid',
          'eventParamsMatch': {'plan': 'gold', 'items': 3},
        },
        'targeting': {
          'envs': ['staging'],
          'organizations': ['north'],
          'excludeOrganizations': ['south'],
          'roles': ['admin'],
          'platforms': ['web'],
          'allowUserIds': ['user-1'],
        },
      }),
      message('b', {
        'trigger': {'type': 'on_route', 'routePath': '/home'},
      }),
      {'id': 'broken', 'enabled': 'yes'},
    ]);
    expect(known.events, {'paid'});
    expect(known.params, {'plan', 'items'});
    expect(known.paramTexts, {'gold'});
    expect(known.routes, {'/home'});
    expect(known.envs, {'staging'});
    expect(known.organizations, {'north', 'south'});
    expect(known.roles, {'admin'});
    expect(known.platforms, {'android', 'ios', 'web'});
    expect(known.userIds, {'user-1'});
  });
}
