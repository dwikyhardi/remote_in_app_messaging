import 'dart:math';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import '../editor/words.dart';
import '../format.dart';

/// What happens to one message for one person.
class MessageAnswer {
  const MessageAnswer({
    required this.name,
    required this.title,
    required this.fits,
    required this.shows,
    required this.reasons,
  });

  /// The id, or the place in the list when there is no id.
  final String name;

  /// Title of the first variant that has one.
  final String title;

  /// Every rule lets this person through.
  final bool fits;

  /// It is the one message that shows.
  final bool shows;

  /// Why it does not fit. Empty when [fits].
  final List<String> reasons;
}

/// The variant of the message that shows.
class VariantAnswer {
  const VariantAnswer({
    required this.index,
    required this.total,
    required this.title,
    required this.delay,
  });

  /// Null when only the phone knows it: it keeps the variant this person saw
  /// first.
  final int? index;
  final int total;
  final String title;
  final Duration delay;
}

class AudienceAnswer {
  const AudienceAnswer({required this.messages, required this.variant});

  /// In the order of the list.
  final List<MessageAnswer> messages;

  /// Null when no message shows.
  final VariantAnswer? variant;

  MessageAnswer? get shown =>
      messages.where((message) => message.shows).firstOrNull;
}

/// Reads one raw message the way apps do, or returns null when they skip it.
InAppMessage? readMessage(Map<String, dynamic> raw) =>
    const InAppMessagesParser().parseMap([raw]).firstOrNull;

/// Asks the package's own engine which of [messages] shows, and why the others
/// do not.
///
/// The engine only answers "yes" or "no". The reasons come from asking it again
/// about a message that carries a single rule at a time, so no rule is written
/// down twice.
Future<AudienceAnswer> checkAudience({
  required List<Map<String, dynamic>> messages,
  required IamTriggerContext happened,
  required IamUserContext person,
  required DateTime now,
  Map<String, IamMessageState> history = const {},
}) async {
  Future<EligibleMessage?> ask(
    List<InAppMessage> candidates, {
    IamTriggerContext happened = const IamTriggerContext.launch(),
    bool withHistory = false,
  }) async {
    // The engine writes to its store, so every question gets a new one.
    final store = InMemoryIamStateStore();
    if (withHistory) {
      for (final message in candidates) {
        final state = history[message.id];
        if (state == null) continue;
        // Once seen, a variant shows again even if its weight is 0 by now. Only
        // the phone knows which one it was, but one without an image cannot
        // have been seen in the layout that needs one.
        final seen = message.variants.indexWhere(
          (variant) => (variant.content.imageUrl ?? '').isNotEmpty,
        );
        await store.write(
          message.id,
          _isSeen(state)
              ? state.copyWith(stickyVariantIndex: max(0, seen))
              : state,
        );
      }
    }
    final engine = InAppMessagingEngine(stateStore: store, now: () => now);
    return await engine.evaluate(
      messages: candidates,
      triggerCtx: happened,
      user: person,
      globallyEnabled: true,
    );
  }

  final read = [for (final raw in messages) readMessage(raw)];
  final winner = await ask(
    [...read.nonNulls],
    happened: happened,
    withHistory: true,
  );

  final answers = <MessageAnswer>[];
  for (final (i, raw) in messages.indexed) {
    final message = read[i];
    final fits =
        message != null &&
        await ask([message], happened: happened, withHistory: true) != null;
    final id = raw['id'];
    answers.add(
      MessageAnswer(
        name: id is String && id.isNotEmpty ? id : 'Message ${i + 1}',
        title:
            message?.variants
                .map((variant) => variant.content.title)
                .where((title) => title.isNotEmpty)
                .firstOrNull ??
            '',
        fits: fits,
        shows: winner != null && identical(message, winner.message),
        reasons: [
          if (message == null)
            for (final issue in checkMessage(raw)) _skipped(issue)
          else if (!fits)
            ...await _reasons(ask, message, raw, happened, person, history),
        ],
      ),
    );
  }
  return AudienceAnswer(
    messages: answers,
    variant: winner == null
        ? null
        : _variant(winner, isSeen: _isSeen(history[winner.message.id])),
  );
}

String _skipped(Issue issue) =>
    'Apps skip it because of "${fieldLabel(issue.path)}": ${issue.message}';

bool _isSeen(IamMessageState? state) =>
    state != null && (state.impressions > 0 || state.dismissed);

typedef _Ask = Future<EligibleMessage?> Function(
  List<InAppMessage> candidates, {
  IamTriggerContext happened,
  bool withHistory,
});

VariantAnswer _variant(EligibleMessage winner, {required bool isSeen}) {
  final total = winner.message.variants.length;
  final isRemembered = isSeen && total > 1;
  return VariantAnswer(
    index: isRemembered ? null : winner.variantIndex,
    total: total,
    title: isRemembered ? '' : winner.variant.content.title,
    delay: Duration(milliseconds: winner.message.trigger.delayMs),
  );
}

Future<List<String>> _reasons(
  _Ask ask,
  InAppMessage message,
  Map<String, dynamic> raw,
  IamTriggerContext happened,
  IamUserContext person,
  Map<String, IamMessageState> history,
) async {
  // Shows to everybody whenever the app opens, until a rule is put back.
  final open = InAppMessage(id: message.id, variants: const [IamVariant()]);
  final targeting = message.targeting;
  final frequency = message.frequency;
  final reasons = <String>[];

  Future<bool> passes(InAppMessage rule, {bool withHistory = false}) async =>
      await ask([rule], withHistory: withHistory) != null;

  Future<void> onlyFor(IamTargeting rule, String reason) async {
    if (!await passes(open.copyWith(targeting: rule))) reasons.add(reason);
  }

  if (!await passes(open.copyWith(enabled: message.enabled))) {
    reasons.add('It is switched off.');
  }
  if (!await passes(open.copyWith(startAt: message.startAt))) {
    reasons.add(
      'It has not started yet. It starts on '
      '${formatMessageDate(raw['startAt'])}.',
    );
  }
  if (!await passes(open.copyWith(endAt: message.endAt))) {
    reasons.add('It ended on ${formatMessageDate(raw['endAt'])}.');
  }
  reasons.addAll(await _triggerReasons(ask, open, message.trigger, happened));

  await onlyFor(
    IamTargeting(platforms: targeting.platforms),
    'Only for ${_list(targeting.platforms)}; this person uses '
    '${_orNone(person.platform, 'no known phone system')}.',
  );
  await onlyFor(
    IamTargeting(envs: targeting.envs),
    'Only for the environment ${_list(targeting.envs)}; this person uses '
    '${_orNone(person.env, 'no known environment')}.',
  );
  await onlyFor(
    IamTargeting(minAppVersion: targeting.minAppVersion),
    'Only for app version ${targeting.minAppVersion} or newer; this person '
    'has ${_orNone(person.appVersion, 'no known version')}.',
  );
  await onlyFor(
    IamTargeting(maxAppVersion: targeting.maxAppVersion),
    'Only for app version ${targeting.maxAppVersion} or older; this person '
    'has ${_orNone(person.appVersion, 'no known version')}.',
  );
  await onlyFor(
    IamTargeting(organizations: targeting.organizations),
    'Only for the organization ${_list(targeting.organizations)}; this person '
    'is in ${person.organizationId ?? 'none'}.',
  );
  await onlyFor(
    IamTargeting(excludeOrganizations: targeting.excludeOrganizations),
    'Hidden from the organization ${person.organizationId}.',
  );
  await onlyFor(
    IamTargeting(roles: targeting.roles),
    'Only for the role ${_list(targeting.roles)}; this person has '
    '${person.roles.isEmpty ? 'no role' : _list(person.roles, 'and')}.',
  );
  await onlyFor(
    IamTargeting(allowUserIds: targeting.allowUserIds),
    'Only for ${count(targeting.allowUserIds.length, 'chosen user')}; '
    '${_orNone(person.userId, 'a person without a user id')} is not on that '
    'list.',
  );
  await onlyFor(
    IamTargeting(denyUserIds: targeting.denyUserIds),
    'Hidden from the user ${_orNone(person.userId, 'without a user id')}.',
  );
  for (final rule in targeting.rules) {
    await onlyFor(
      IamTargeting(rules: [rule]),
      _ruleReason(rule, person.attributes[rule.attribute]),
    );
  }

  final closedRule = IamFrequency(dismissBehavior: frequency.dismissBehavior);
  if (!await passes(open.copyWith(frequency: closedRule), withHistory: true)) {
    reasons.add(
      'This person closed it before, and it does not come back after that.',
    );
  }
  final limitRule = IamFrequency(
    maxImpressions: frequency.maxImpressions,
    dismissBehavior: IamDismissBehavior.allowRetry,
  );
  if (!await passes(open.copyWith(frequency: limitRule), withHistory: true)) {
    final times = count(history[message.id]?.impressions ?? 0, 'time');
    reasons.add(
      'It may show ${count(frequency.maxImpressions!, 'time')}; this person '
      'has seen it $times.',
    );
  }
  final variantRule = open.copyWith(
    variants: message.variants,
    frequency: const IamFrequency(
      dismissBehavior: IamDismissBehavior.allowRetry,
    ),
  );
  if (!await passes(variantRule, withHistory: true)) {
    reasons.add(
      message.variants.isEmpty
          ? 'It has no content: there are no variants.'
          : 'None of its variants can be picked: every weight is 0 or less.',
    );
  } else if (!await passes(
    variantRule.copyWith(layout: message.layout),
    withHistory: true,
  )) {
    final who = message.variants.length == 1
        ? 'it'
        : 'the variant for this person';
    reasons.add(
      'It only shows an image, and $who has none. Apps with version 0.2.0 or '
      'older of the package still count it as shown, and skip the messages '
      'after it.',
    );
  }
  return reasons;
}

String _ruleReason(IamTargetingRule rule, Object? reported) {
  final what = '"${rule.attribute}"';
  final has = switch (reported) {
    null || '' || [] => 'none',
    final List<Object?> values => _list([for (final v in values) '$v'], 'and'),
    _ => '$reported',
  };
  final limit = rule.values.firstOrNull ?? '';
  return switch (rule.op) {
    .anyOf when rule.values.isEmpty =>
      'It asks for $what without naming a value, so it never shows.',
    .atLeast || .atMost when num.tryParse(limit) == null =>
      'It compares $what with a number, but names none, so it never shows.',
    .anyOf => 'Only when $what is ${_list(rule.values)}; this person has $has.',
    .noneOf =>
      'Hidden when $what is ${_list(rule.values)}; this person has '
          '$has.',
    .atLeast => 'Only when $what is at least $limit; this person has $has.',
    .atMost => 'Only when $what is at most $limit; this person has $has.',
    .isSet => 'Only when $what has a value; this person has $has.',
    .isNotSet => 'Only when $what has no value; this person has $has.',
  };
}

Future<List<String>> _triggerReasons(
  _Ask ask,
  InAppMessage open,
  IamTrigger trigger,
  IamTriggerContext happened,
) async {
  Future<bool> passes(IamTrigger rule) async =>
      await ask([open.copyWith(trigger: rule)], happened: happened) != null;

  if (await passes(trigger)) return const [];
  switch (trigger.type) {
    case IamTriggerType.onLaunch:
      return ['Only shows when the app starts.'];
    case IamTriggerType.onRoute:
      final path = trigger.routePath ?? '';
      return [
        if (path.isEmpty)
          'It waits for a screen, but no screen is named, so it never shows.'
        else
          'Only shows when the screen $path opens.',
      ];
    case IamTriggerType.onEvent:
      final name = trigger.eventName ?? '';
      if (name.isEmpty) {
        return [
          'It waits for an event, but no event is named, so it never shows.',
        ];
      }
      if (!await passes(trigger.copyWith(eventParamsMatch: const {}))) {
        return ['Only shows on the event $name.'];
      }
      final sent = (happened as IamTriggerEvent).params;
      final reasons = <String>[];
      for (final MapEntry(:key, :value) in trigger.eventParamsMatch.entries) {
        if (await passes(trigger.copyWith(eventParamsMatch: {key: value}))) {
          continue;
        }
        final got = sent.containsKey(key) ? _value(sent[key]) : 'no "$key"';
        reasons.add(
          value is Map || value is List
              ? 'It waits for a list or an object in "$key", which never '
                    'matches.'
              : 'Only shows when "$key" is ${_value(value)}; this event has '
                    '$got.',
        );
      }
      return reasons;
  }
}

String _value(Object? value) => switch (value) {
  null => 'empty',
  String() => '"$value"',
  num() => 'the number $value',
  _ => '$value',
};

String _orNone(String value, String none) => value.isEmpty ? none : value;

/// `a`, `a or b`, `a, b or c`.
String _list(List<String> names, [String word = 'or']) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(', ')} $word ${names.last}';

/// Values the messages ask for, to choose from instead of typing.
class KnownValues {
  KnownValues(List<Map<String, dynamic>> messages)
    : this._([for (final raw in messages) ?readMessage(raw)]);

  KnownValues._(List<InAppMessage> messages)
    : routes = {for (final m in messages) ?m.trigger.routePath},
      events = {for (final m in messages) ?m.trigger.eventName},
      params = {for (final m in messages) ...m.trigger.eventParamsMatch.keys},
      paramTexts = {
        for (final m in messages)
          ...m.trigger.eventParamsMatch.values.whereType<String>(),
      },
      platforms = {
        'android',
        'ios',
        for (final m in messages) ...m.targeting.platforms,
      },
      envs = {for (final m in messages) ...m.targeting.envs},
      organizations = {
        for (final m in messages) ...[
          ...m.targeting.organizations,
          ...m.targeting.excludeOrganizations,
        ],
      },
      roles = {for (final m in messages) ...m.targeting.roles},
      userIds = {
        for (final m in messages) ...[
          ...m.targeting.allowUserIds,
          ...m.targeting.denyUserIds,
        ],
      } {
    for (final message in messages) {
      for (final rule in message.targeting.rules) {
        if (rule.attribute.isEmpty) continue;
        (attributes[rule.attribute] ??= {}).addAll(rule.values);
      }
    }
  }

  final Set<String> routes;
  final Set<String> events;
  final Set<String> params;
  final Set<String> paramTexts;
  final Set<String> platforms;
  final Set<String> envs;
  final Set<String> organizations;
  final Set<String> roles;
  final Set<String> userIds;

  /// What rules ask for, with the values they name.
  final attributes = <String, Set<String>>{};
}
