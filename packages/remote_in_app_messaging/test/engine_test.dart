import 'package:flutter_test/flutter_test.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

InAppMessage _baseMessage({
  String id = 'm1',
  IamTriggerType triggerType = IamTriggerType.onLaunch,
  String? routePath,
  String? eventName,
  Map<String, dynamic> eventParamsMatch = const <String, dynamic>{},
  IamTargeting targeting = const IamTargeting(),
  IamFrequency frequency = const IamFrequency(),
  List<IamVariant> variants = const <IamVariant>[
    IamVariant(content: IamContent(title: 'A')),
  ],
  DateTime? startAt,
  DateTime? endAt,
  bool enabled = true,
  IamLayout layout = IamLayout.modal,
}) {
  return InAppMessage(
    id: id,
    enabled: enabled,
    layout: layout,
    startAt: startAt,
    endAt: endAt,
    trigger: IamTrigger(
      type: triggerType,
      routePath: routePath,
      eventName: eventName,
      eventParamsMatch: eventParamsMatch,
    ),
    targeting: targeting,
    frequency: frequency,
    variants: variants,
  );
}

const IamUserContext _androidProdUser = IamUserContext(
  userId: 'u1',
  platform: 'android',
  env: 'production',
  appVersion: '1.13.0',
  organizationId: 'orgA',
  roles: <String>['member'],
);

Future<EligibleMessage?> _eval(
  InAppMessage message, {
  IamTriggerContext ctx = const IamTriggerContext.launch(),
  IamStateStore? store,
  DateTime? now,
  IamUserContext user = _androidProdUser,
}) {
  final engine = InAppMessagingEngine(
    stateStore: store ?? InMemoryIamStateStore(),
    now: now == null ? null : () => now,
  );
  return engine.evaluate(
    messages: <InAppMessage>[message],
    triggerCtx: ctx,
    user: user,
    globallyEnabled: true,
  );
}

Future<bool> _fits(
  List<IamTargetingRule> rules,
  Map<String, Object?> attributes,
) async =>
    await _eval(
      _baseMessage(targeting: IamTargeting(rules: rules)),
      user: _androidProdUser.copyWith(attributes: attributes),
    ) !=
    null;

void main() {
  group('InAppMessagingEngine - gates', () {
    test('global disabled → null', () async {
      final engine = InAppMessagingEngine(stateStore: InMemoryIamStateStore());
      final res = await engine.evaluate(
        messages: <InAppMessage>[_baseMessage()],
        triggerCtx: const IamTriggerContext.launch(),
        user: _androidProdUser,
        globallyEnabled: false,
      );
      expect(res, isNull);
    });

    test('message.enabled=false → skipped', () async {
      final res = await _eval(_baseMessage(enabled: false));
      expect(res, isNull);
    });

    test('schedule: before startAt → skipped', () async {
      final res = await _eval(
        _baseMessage(startAt: DateTime.utc(2025)),
        now: DateTime.utc(2024, 12, 31),
      );
      expect(res, isNull);
    });

    test('schedule: after endAt → skipped', () async {
      final res = await _eval(
        _baseMessage(endAt: DateTime.utc(2026)),
        now: DateTime.utc(2026, 1, 2),
      );
      expect(res, isNull);
    });
  });

  group('InAppMessagingEngine - triggers', () {
    test('route path matches', () async {
      final res = await _eval(
        _baseMessage(triggerType: IamTriggerType.onRoute, routePath: '/home'),
        ctx: const IamTriggerContext.route('/home'),
      );
      expect(res, isNotNull);
    });

    test('route path mismatch → null', () async {
      final res = await _eval(
        _baseMessage(triggerType: IamTriggerType.onRoute, routePath: '/home'),
        ctx: const IamTriggerContext.route('/other'),
      );
      expect(res, isNull);
    });

    test('event name + params match', () async {
      final res = await _eval(
        _baseMessage(
          triggerType: IamTriggerType.onEvent,
          eventName: 'card_activated',
          eventParamsMatch: const <String, dynamic>{'status': 'success'},
        ),
        ctx: const IamTriggerContext.event(
          'card_activated',
          params: <String, dynamic>{'status': 'success', 'extra': 1},
        ),
      );
      expect(res, isNotNull);
    });

    test('event params mismatch → null', () async {
      final res = await _eval(
        _baseMessage(
          triggerType: IamTriggerType.onEvent,
          eventName: 'card_activated',
          eventParamsMatch: const <String, dynamic>{'status': 'success'},
        ),
        ctx: const IamTriggerContext.event(
          'card_activated',
          params: <String, dynamic>{'status': 'failure'},
        ),
      );
      expect(res, isNull);
    });

    test('event params match lists and objects by content', () async {
      Future<EligibleMessage?> evaluate(Object? wanted, Object? sent) => _eval(
        _baseMessage(
          triggerType: IamTriggerType.onEvent,
          eventName: 'order',
          eventParamsMatch: {'items': wanted},
        ),
        ctx: IamTriggerContext.event('order', params: {'items': sent}),
      );
      expect(await evaluate(['a', 1], ['a', 1]), isNotNull);
      expect(
        await evaluate(
          {
            'a': [1],
          },
          {
            'a': [1],
          },
        ),
        isNotNull,
      );
      expect(await evaluate(3, 3.0), isNotNull);
      expect(await evaluate(['a', 1], [1, 'a']), isNull);
      expect(await evaluate({'a': 1}, {'a': 1, 'b': 2}), isNull);
      expect(await evaluate(3, '3'), isNull);
    });
  });

  group('InAppMessagingEngine - targeting', () {
    test('platform mismatch', () async {
      final res = await _eval(
        _baseMessage(
          targeting: const IamTargeting(platforms: <String>['ios']),
        ),
      );
      expect(res, isNull);
    });

    test('app version below minAppVersion', () async {
      final res = await _eval(
        _baseMessage(
          targeting: const IamTargeting(minAppVersion: '2.0.0'),
        ),
      );
      expect(res, isNull);
    });

    test('organization allow-list excludes user', () async {
      final res = await _eval(
        _baseMessage(
          targeting: const IamTargeting(organizations: <String>['orgB']),
        ),
      );
      expect(res, isNull);
    });

    test('denyUserIds blocks match', () async {
      final res = await _eval(
        _baseMessage(
          targeting: const IamTargeting(denyUserIds: <String>['u1']),
        ),
      );
      expect(res, isNull);
    });

    test('role overlap passes', () async {
      final res = await _eval(
        _baseMessage(
          targeting: const IamTargeting(roles: <String>['admin', 'member']),
        ),
      );
      expect(res, isNotNull);
    });

    test('rules compare what the host reports', () async {
      const reported = <String, Object?>{
        'plan': 'gold',
        'points': 250,
        'rating': 4.5,
        'whole': 3.0,
        'typed': '90',
        'member': true,
        'interests': ['food', 'travel'],
        'scores': [10, 80],
        'nothing': null,
        'blank': '',
        'empty': <String>[],
      };
      for (final (attribute, op, values, shows) in [
        ('plan', IamRuleOp.anyOf, ['silver', 'gold'], true),
        ('plan', IamRuleOp.anyOf, ['Gold'], false),
        ('plan', IamRuleOp.anyOf, <String>[], false),
        ('points', IamRuleOp.anyOf, ['250'], true),
        ('points', IamRuleOp.anyOf, ['250.0'], true),
        ('rating', IamRuleOp.anyOf, ['4.5'], true),
        ('whole', IamRuleOp.anyOf, ['3'], true),
        ('member', IamRuleOp.anyOf, ['true'], true),
        ('interests', IamRuleOp.anyOf, ['music', 'travel'], true),
        ('interests', IamRuleOp.anyOf, ['music'], false),
        ('missing', IamRuleOp.anyOf, ['gold'], false),
        ('plan', IamRuleOp.noneOf, ['silver'], true),
        ('plan', IamRuleOp.noneOf, ['gold'], false),
        ('interests', IamRuleOp.noneOf, ['travel'], false),
        ('missing', IamRuleOp.noneOf, ['gold'], true),
        ('points', IamRuleOp.atLeast, ['250'], true),
        ('points', IamRuleOp.atLeast, ['250.5'], false),
        ('typed', IamRuleOp.atLeast, ['100'], false),
        ('scores', IamRuleOp.atLeast, ['50'], true),
        ('plan', IamRuleOp.atLeast, ['0'], false),
        ('missing', IamRuleOp.atLeast, ['0'], false),
        ('points', IamRuleOp.atLeast, ['many'], false),
        ('points', IamRuleOp.atLeast, <String>[], false),
        ('points', IamRuleOp.atMost, ['250'], true),
        ('points', IamRuleOp.atMost, ['249'], false),
        ('missing', IamRuleOp.atMost, ['1000'], false),
        ('plan', IamRuleOp.isSet, <String>[], true),
        ('nothing', IamRuleOp.isSet, <String>[], false),
        ('blank', IamRuleOp.isSet, <String>[], false),
        ('empty', IamRuleOp.isSet, <String>[], false),
        ('missing', IamRuleOp.isNotSet, <String>[], true),
        ('plan', IamRuleOp.isNotSet, <String>[], false),
      ]) {
        final rule = IamTargetingRule(
          attribute: attribute,
          op: op,
          values: values,
        );
        expect(
          await _fits([rule], reported),
          shows,
          reason: '$rule',
        );
      }
    });

    test('every rule must fit', () async {
      const gold = IamTargetingRule(attribute: 'plan', values: ['gold']);
      const rich = IamTargetingRule(
        attribute: 'points',
        op: IamRuleOp.atLeast,
        values: ['100'],
      );
      const person = {'plan': 'gold', 'points': 50};
      expect(await _fits([gold], person), isTrue);
      expect(await _fits([gold, rich], person), isFalse);
      expect(await _fits([gold, rich], {...person, 'points': 100}), isTrue);
    });
  });

  group('InAppMessagingEngine - frequency', () {
    test('maxImpressions cap', () async {
      final store = InMemoryIamStateStore();
      await store.write(
        'm1',
        const IamMessageState(impressions: 3),
      );
      final res = await _eval(
        _baseMessage(frequency: const IamFrequency(maxImpressions: 3)),
        store: store,
      );
      expect(res, isNull);
    });

    test('dismissed + doNotShowAgain → skipped', () async {
      final store = InMemoryIamStateStore();
      await store.write('m1', const IamMessageState(dismissed: true));
      final res = await _eval(_baseMessage(), store: store);
      expect(res, isNull);
    });

    test('dismissed + allowRetry → still eligible', () async {
      final store = InMemoryIamStateStore();
      await store.write('m1', const IamMessageState(dismissed: true));
      final res = await _eval(
        _baseMessage(
          frequency: const IamFrequency(
            dismissBehavior: IamDismissBehavior.allowRetry,
          ),
        ),
        store: store,
      );
      expect(res, isNotNull);
    });

    for (final behavior in IamDismissBehavior.values) {
      test('tapped + ${behavior.name} → skipped', () async {
        final store = InMemoryIamStateStore();
        await store.write('m1', const IamMessageState(ctaClicked: true));
        final res = await _eval(
          _baseMessage(frequency: IamFrequency(dismissBehavior: behavior)),
          store: store,
        );
        expect(res, isNull);
      });
    }
  });

  group('InAppMessagingEngine - variants', () {
    test('total weight zero → ineligible', () async {
      final res = await _eval(
        _baseMessage(
          variants: const <IamVariant>[
            IamVariant(weight: 0, content: IamContent(title: 'A')),
            IamVariant(weight: -5, content: IamContent(title: 'B')),
          ],
        ),
      );
      expect(res, isNull);
    });

    test(
      'a pick without a user id is not kept for the user who logs in',
      () async {
        final store = InMemoryIamStateStore();
        final message = _baseMessage(
          variants: const <IamVariant>[IamVariant(), IamVariant()],
        );
        final picks = <int>{};
        for (var i = 0; i < 20; i++) {
          await store.clear();
          await _eval(message, store: store, user: const IamUserContext());
          final user = IamUserContext(userId: 'user-$i');
          picks.add(
            (await _eval(message, store: store, user: user))!.variantIndex,
          );
        }
        expect(picks, {0, 1});
      },
    );

    test('variant choice is sticky across evaluations', () async {
      final store = InMemoryIamStateStore();
      final msg = _baseMessage(
        variants: const <IamVariant>[
          IamVariant(weight: 50, content: IamContent(title: 'A')),
          IamVariant(weight: 50, content: IamContent(title: 'B')),
        ],
      );
      final r1 = await _eval(msg, store: store);
      final r2 = await _eval(msg, store: store);
      expect(r1!.variantIndex, equals(r2!.variantIndex));
      expect(store.read('m1')?.stickyVariantIndex, equals(r1.variantIndex));
    });

    test('image-only without image → the next message gets its turn', () async {
      final store = InMemoryIamStateStore();
      final engine = InAppMessagingEngine(stateStore: store);
      Future<EligibleMessage?> evaluate(String? imageUrl) => engine.evaluate(
        messages: <InAppMessage>[
          _baseMessage(
            id: 'picture',
            layout: IamLayout.imageOnlyModal,
            variants: <IamVariant>[
              IamVariant(content: IamContent(imageUrl: imageUrl)),
            ],
          ),
          _baseMessage(id: 'next'),
        ],
        triggerCtx: const IamTriggerContext.launch(),
        user: _androidProdUser,
        globallyEnabled: true,
      );

      for (final missing in <String?>[null, '', 'data:image/png;base64,AA']) {
        expect((await evaluate(missing))?.message.id, 'next');
        expect(store.read('picture'), isNull);
      }
      expect(
        (await evaluate('https://example.com/a.png'))?.message.id,
        'picture',
      );
    });
  });
}
