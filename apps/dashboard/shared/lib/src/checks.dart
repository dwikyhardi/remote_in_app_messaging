import 'diff.dart';
import 'fields.dart';

/// How serious an [Issue] is.
enum IssueLevel {
  /// The package would skip the whole message, or refuse what it asks for.
  /// Blocks publishing.
  error,

  /// The message loads, but probably does not do what its author wants.
  warning,
}

/// One problem found in a message.
class Issue {
  const Issue(this.level, this.code, this.path, this.message);

  factory Issue.fromJson(Map<String, dynamic> json) => Issue(
    IssueLevel.values.byName(json['level'] as String),
    json['code'] as String,
    json['path'] as String,
    json['message'] as String,
  );

  final IssueLevel level;

  /// Stable snake_case name, such as `end_before_start`.
  final String code;

  /// Where the problem is, such as `variants[0].content.imageUrl`.
  final String path;

  /// One plain sentence that says what is wrong and how to fix it.
  final String message;

  Map<String, dynamic> toJson() => {
    'level': level.name,
    'code': code,
    'path': path,
    'message': message,
  };
}

/// Checks one raw message.
///
/// Reports an [IssueLevel.error] when the package's `InAppMessagesParser`
/// would skip the message, or when apps refuse an address in it. Warnings
/// about how it behaves only appear once the errors are gone.
List<Issue> checkMessage(Object? entry) {
  if (entry is! Map || entry.keys.any((key) => key is! String)) {
    return const [
      Issue(
        .error,
        'not_an_object',
        '',
        'This entry is not a message. Replace it with an object that has an '
            '"id", or remove it.',
      ),
    ];
  }
  // Like the package, which takes any map here but not further inside.
  final message = Map<String, dynamic>.from(entry);
  final found = _Findings();
  final id = message['id'];
  if (id == null || id == '') {
    found.error(
      'id_missing',
      'id',
      'Every message needs an id. Give it a short unique name, such as '
          'summer_sale.',
    );
  }
  _checkObject(found, messageFields, message, '');
  if (found.errors.isNotEmpty) return found.errors;

  _checkWhen(found, message);
  _checkWho(found, message['targeting'] as Map<String, dynamic>? ?? const {});
  _checkVariants(found, message);
  return found.errors.isNotEmpty ? found.errors : found.warnings;
}

/// Checks a list of raw messages, including ids used twice. Paths start with
/// `messages[i].`.
List<Issue> checkMessages(List<Object?> messages) {
  final issues = <Issue>[];
  final ids = <String>{};
  for (final (i, message) in messages.indexed) {
    for (final issue in checkMessage(message)) {
      final path = issue.path.isEmpty
          ? 'messages[$i]'
          : 'messages[$i].${issue.path}';
      issues.add(Issue(issue.level, issue.code, path, issue.message));
    }
    final id = message is Map ? message['id'] : null;
    if (id is String && id.isNotEmpty && !ids.add(id)) {
      issues.add(
        Issue(
          .error,
          'duplicate_id',
          'messages[$i].id',
          'The id "$id" is already used by an earlier message. Apps would mix '
              'up how often each was shown, so give this one its own id.',
        ),
      );
    }
  }
  return issues;
}

class _Findings {
  final errors = <Issue>[];
  final warnings = <Issue>[];

  void error(String code, String path, String message) =>
      errors.add(Issue(.error, code, path, message));

  void warn(String code, String path, String message) =>
      warnings.add(Issue(.warning, code, path, message));

  void wrongType(String path, String expected) =>
      error('wrong_type', path, 'This has to be $expected.');

  void noEffect(String path, String message) =>
      warn('no_effect', path, message);
}

void _checkObject(
  _Findings found,
  ObjectType type,
  Object? value,
  String path,
) {
  if (value is! Map<String, dynamic>) {
    found.wrongType(path, 'an object, such as {"key": "value"}');
    return;
  }
  for (final MapEntry(key: name, value: fieldType) in type.fields.entries) {
    final Object? field = value[name];
    if (field == null) continue;
    _checkField(found, fieldType, field, path.isEmpty ? name : '$path.$name');
  }
  _checkPrecedence(found, type, value, path);
  _checkSpelling(found, type, value, path);
}

void _checkField(_Findings found, FieldType type, Object value, String path) {
  switch (type) {
    case TextType():
      if (value is! String) found.wrongType(path, 'text in quotes');
    case ColorType():
      if (value is! String) {
        found.wrongType(path, 'a color in quotes, such as "#1E88E5"');
      } else if (value.isNotEmpty && colorDigits(value) == null) {
        found.warn(
          'color_invalid',
          path,
          'Apps ignore the color "$value". Write it as #RRGGBB, or #AARRGGBB '
              'to make it see-through.',
        );
      }
    case DateType():
      if (value is! String) {
        found.wrongType(path, 'a date in quotes, such as $_exampleDate');
      } else if (DateTime.tryParse(value) == null) {
        found.error(
          'date_invalid',
          path,
          '"$value" is not a date apps can read. Write it like $_exampleDate.',
        );
      } else {
        _checkDate(found, value, path);
      }
    case BoolType():
      if (value is! bool) {
        found.wrongType(path, 'true or false, without quotes');
      }
    case NumberType(:final canBeNegative):
      if (value is! num) {
        found.wrongType(path, 'a number, without quotes');
      } else if (value < 0 && !canBeNegative) {
        found.warn(
          'number_negative',
          path,
          'A size below 0 can break the message on screen. Use 0 or more.',
        );
      }
    case WholeNumberType():
      // Apps skip a message with a number too large to be stored (1e999).
      if (value is! num || !value.isFinite) {
        found.wrongType(path, 'a whole number, without quotes');
      } else if (value % 1 != 0) {
        found.warn(
          'number_cut',
          path,
          'Only whole numbers work here: apps read $value as '
              '${value.toInt()}.',
        );
      }
    case ChoiceType(:final values):
      if (!values.contains(value)) {
        found.error(
          'unknown_value',
          path,
          'The package does not know ${value is String ? '"$value"' : value} '
              'here. Use one of: ${values.join(', ')}.',
        );
      }
    case TextListType():
      if (value is! List) {
        found.wrongType(path, 'a list of texts, such as ["one", "two"]');
        return;
      }
      for (final (i, item) in value.indexed) {
        if (item is! String) found.wrongType('$path[$i]', 'text in quotes');
      }
    case FreeObjectType():
      if (value is! Map<String, dynamic>) {
        found.wrongType(path, 'an object, such as {"key": "value"}');
      }
    case ObjectType():
      _checkObject(found, type, value, path);
    case ObjectListType(item: final itemType):
      if (value is! List) {
        found.wrongType(path, 'a list');
        return;
      }
      for (final (i, item) in value.indexed) {
        _checkObject(found, itemType, item, '$path[$i]');
      }
  }
}

void _checkPrecedence(
  _Findings found,
  ObjectType type,
  Map<String, dynamic> value,
  String path,
) {
  String? winner;
  for (final group in type.precedence) {
    final used = group.where((name) => value[name] != null).toList();
    if (used.isEmpty) continue;
    if (winner == null) {
      winner = used.first;
      continue;
    }
    for (final name in used) {
      found.noEffect(
        '$path.$name',
        '"$name" is ignored because "$winner" is also set. Remove one of them.',
      );
    }
  }
}

void _checkSpelling(
  _Findings found,
  ObjectType type,
  Map<String, dynamic> value,
  String path,
) {
  String plain(String name) =>
      name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

  for (final name in value.keys) {
    if (type.fields.containsKey(name)) continue;
    for (final known in type.fields.keys) {
      if (plain(known) != plain(name)) continue;
      found.warn(
        'field_misspelled',
        path.isEmpty ? name : '$path.$name',
        'Apps ignore "$name". Did you mean "$known"?',
      );
    }
  }
}

const _exampleDate = '2026-01-31T09:00:00Z';

/// `DateTime.parse` turns 30 February into 2 March instead of refusing it.
void _checkDate(_Findings found, String value, String path) {
  final written = RegExp(r'^(\d{4})-?(\d\d)-?(\d\d)(?![-\d])')
      .firstMatch(value);
  if (written != null) {
    final [year, month, day] = [
      for (var i = 1; i <= 3; i++) int.parse(written[i]!),
    ];
    final real = DateTime.utc(year, month, day);
    if (real.month != month || real.day != day) {
      found.warn(
        'date_rolls_over',
        path,
        'There is no such day. Apps read it as '
            '${real.toIso8601String().substring(0, 10)}, so check the month '
            'and the day.',
      );
    }
  }
  if (!DateTime.parse(value).isUtc) {
    found.warn(
      'time_zone_missing',
      path,
      'Without a time zone, every phone reads this date in its own local '
          'time. End it with Z for UTC, or with an offset such as +07:00.',
    );
  }
}

/// The digits of a color as `AARRGGBB`, or null when apps ignore it. The same
/// rule as the package's `parseIamColor`.
String? colorDigits(String value) {
  final digits = RegExp(
    r'^\s*#?\s*([0-9a-fA-F]{6}|[0-9a-fA-F]{8})\s*$',
  ).firstMatch(value)?[1];
  return digits?.length == 6 ? 'FF$digits' : digits;
}

void _checkWhen(_Findings found, Map<String, dynamic> message) {
  final startAt = _instant(message['startAt']);
  final endAt = _instant(message['endAt']);
  if (startAt != null && endAt != null && !endAt.isAfter(startAt)) {
    found.warn(
      'end_before_start',
      'endAt',
      'The end is not after the start, so this message never shows. Move the '
          'end to a later time.',
    );
  }

  final trigger = message['trigger'] as Map<String, dynamic>? ?? const {};
  final type = trigger['type'] ?? 'on_launch';
  final params = trigger['eventParamsMatch'] as Map<String, dynamic>? ?? {};
  if (type == 'on_route' && _blank(trigger['routePath'])) {
    found.warn(
      'route_missing',
      'trigger.routePath',
      'This message waits for a screen, but no screen is named, so it never '
          'shows. Add the exact path, such as /home.',
    );
  }
  if (type == 'on_event' && _blank(trigger['eventName'])) {
    found.warn(
      'event_missing',
      'trigger.eventName',
      'This message waits for an event, but no event is named, so it never '
          'shows. Add the exact event name.',
    );
  }
  if (type != 'on_route' && !_blank(trigger['routePath'])) {
    found.noEffect(
      'trigger.routePath',
      'The screen path is ignored because the trigger is $type. Change the '
          'trigger to on_route, or remove the path.',
    );
  }
  if (type != 'on_event' && !_blank(trigger['eventName'])) {
    found.noEffect(
      'trigger.eventName',
      'The event name is ignored because the trigger is $type. Change the '
          'trigger to on_event, or remove the name.',
    );
  }
  if (type != 'on_event' && params.isNotEmpty) {
    found.noEffect(
      'trigger.eventParamsMatch',
      'The event details are ignored because the trigger is $type. Change the '
          'trigger to on_event, or remove them.',
    );
  }
  for (final MapEntry(:key, :value) in params.entries) {
    if (type == 'on_event' && (value is Map || value is List)) {
      found.warn(
        'event_param_never_matches',
        'trigger.eventParamsMatch.$key',
        'Apps cannot compare lists or objects, so this message never shows. '
            'Use a text, a number, or true or false.',
      );
    }
  }
  if (_whole(trigger['delayMs'], 0) < 0) {
    found.warn(
      'delay_negative',
      'trigger.delayMs',
      'A delay below 0 counts as no delay. Use 0 or more milliseconds.',
    );
  }

  final frequency = message['frequency'] as Map<String, dynamic>? ?? const {};
  final most = frequency['maxImpressions'];
  if (most != null && _whole(most, 0) <= 0) {
    found.warn(
      'never_shows',
      'frequency.maxImpressions',
      'A limit of ${_whole(most, 0)} means this message never shows. Use 1 or '
          'more, or remove the limit.',
    );
  }
}

void _checkWho(_Findings found, Map<String, dynamic> targeting) {
  for (final (i, platform) in _texts(targeting['platforms']).indexed) {
    if (platform == 'android' || platform == 'ios') continue;
    found.warn(
      'platform_unknown',
      'targeting.platforms[$i]',
      'The package knows the platforms "android" and "ios", in small letters. '
          '"$platform" only works if your app reports exactly that name.',
    );
  }

  for (final name in ['minAppVersion', 'maxAppVersion']) {
    final version = targeting[name] as String? ?? '';
    if (version.isEmpty || RegExp(r'^\d+(\.\d+)*$').hasMatch(version)) continue;
    found.warn(
      'version_format',
      'targeting.$name',
      'Apps read "$version" as ${_versionParts(version).join('.')}. Use only '
          'numbers and dots, such as 1.13.0.',
    );
  }
  final min = targeting['minAppVersion'] as String? ?? '';
  final max = targeting['maxAppVersion'] as String? ?? '';
  if (min.isNotEmpty && max.isNotEmpty && _compareVersions(min, max) > 0) {
    found.warn(
      'min_above_max',
      'targeting.minAppVersion',
      'The oldest version ($min) is newer than the newest one ($max), so this '
          'message never shows. Swap them or remove one.',
    );
  }

  for (final (shown, hidden, what) in [
    ('allowUserIds', 'denyUserIds', 'user'),
    ('organizations', 'excludeOrganizations', 'organization'),
  ]) {
    final both = _texts(targeting[shown]).toSet();
    for (final (i, name) in _texts(targeting[hidden]).indexed) {
      if (!both.contains(name)) continue;
      found.warn(
        'allowed_and_blocked',
        'targeting.$hidden[$i]',
        'The $what "$name" is in $shown and in $hidden. Blocking wins, so '
            'remove it from one of the two.',
      );
    }
  }

  final rules = [...?targeting['rules'] as List?].cast<Map<String, dynamic>>();
  if (rules.isNotEmpty && min.isEmpty) {
    found.warn(
      'rules_need_version',
      'targeting.rules',
      'Apps with version 0.2.0 or older of the package ignore these rules, so '
          'everyone who fits the rest sees the message there. Set the oldest '
          'app version to the first one that has a newer package.',
    );
  }
  for (final (i, rule) in rules.indexed) {
    _checkRule(found, rule, 'targeting.rules[$i]');
  }
}

void _checkRule(_Findings found, Map<String, dynamic> rule, String path) {
  if (_blank(rule['attribute'])) {
    found.warn(
      'attribute_missing',
      '$path.attribute',
      'This rule does not say what to compare. Write the name your app '
          'reports, such as plan.',
    );
  }
  final values = _texts(rule['values']);
  switch (rule['op'] ?? 'any_of') {
    case 'is_set' || 'is_not_set':
      if (values.isEmpty) return;
      found.noEffect(
        '$path.values',
        'The values are ignored, because this rule only asks whether there is '
            'one. Remove them or choose another comparison.',
      );
    case 'at_least' || 'at_most':
      if (values.isEmpty || num.tryParse(values.first) == null) {
        found.warn(
          'number_needed',
          '$path.values',
          'This rule needs a number, such as 100. Without one the message '
              'never shows.',
        );
      } else if (values.length > 1) {
        found.noEffect(
          '$path.values',
          'Apps compare only with the first number, ${values.first}. Remove '
              'the others.',
        );
      }
    case final op:
      if (values.isNotEmpty) return;
      found.warn(
        'values_missing',
        '$path.values',
        op == 'any_of'
            ? 'Nobody fits a rule without values, so this message never shows. '
                  'Add at least one value.'
            : 'This rule names no values, so it hides the message from nobody. '
                  'Add at least one value, or remove the rule.',
      );
  }
}

void _checkVariants(_Findings found, Map<String, dynamic> message) {
  final variants = (message['variants'] as List? ?? const [])
      .cast<Map<String, dynamic>>();
  if (variants.isEmpty) {
    found.warn(
      'variants_missing',
      'variants',
      'This message has no content, so it never shows. Add at least one '
          'variant.',
    );
    return;
  }

  final weights = [for (final v in variants) _whole(v['weight'], 1)];
  if (weights.every((weight) => weight <= 0)) {
    found.warn(
      'never_shows',
      'variants',
      'Every variant has a weight of 0 or less, so this message never shows. '
          'Give at least one a weight of 1 or more.',
    );
  } else {
    for (final (i, weight) in weights.indexed) {
      if (weight > 0) continue;
      found.warn(
        'variant_never_picked',
        'variants[$i].weight',
        'With a weight of $weight this variant is never picked. Use 1 or '
            'more, or remove the variant.',
      );
    }
  }

  var canTap = false;
  for (final (i, variant) in variants.indexed) {
    final content = variant['content'] as Map<String, dynamic>? ?? const {};
    final path = 'variants[$i].content';
    if (_checkContent(found, message, content, path)) canTap = true;
  }

  final frequency = message['frequency'] as Map<String, dynamic>? ?? const {};
  if (frequency['maxImpressions'] != null) return;
  if (frequency['dismissBehavior'] == 'allow_retry') {
    found.warn(
      'no_limit',
      'frequency.maxImpressions',
      'People who close this message see it again every time it is '
          'triggered, forever. Set maxImpressions to limit how often.',
    );
  } else if (canTap) {
    found.warn(
      'no_limit',
      'frequency.maxImpressions',
      'Apps with version 0.4.0 or older of the package show this message '
          'again after a tap on a button, even one that closes. Set '
          'maxImpressions to limit how often it shows.',
    );
  }
}

/// Returns whether people can tap something other than the close button.
bool _checkContent(
  _Findings found,
  Map<String, dynamic> message,
  Map<String, dynamic> content,
  String path,
) {
  final layout = message['layout'] ?? 'modal';
  final style = content['style'] as Map<String, dynamic>? ?? const {};
  final styleClose = style['showCloseButton'];
  final messageClose = message['showCloseButton'] as bool? ?? true;
  final closeButton = messageClose && styleClose != false;
  final imageOnly = layout == 'image_only_modal';
  final primary = content['primaryCta'] as Map<String, dynamic>?;
  final secondary = content['secondaryCta'] as Map<String, dynamic>?;

  if (styleClose == true && !messageClose) {
    found.noEffect(
      '$path.style.showCloseButton',
      'This setting has no effect, because showCloseButton of the message '
          'itself is off. That hides the close button of every variant.',
    );
  }
  _checkImage(found, content, path, imageOnly: imageOnly);

  if (imageOnly) {
    _checkImageOnly(found, content, style, path);
    if (primary != null) _checkAddress(found, primary, '$path.primaryCta');
    return primary != null;
  }

  if (primary == null &&
      secondary == null &&
      ['title', 'body', 'imageUrl'].every((name) => _blank(content[name]))) {
    found.warn(
      'content_empty',
      path,
      'There is nothing to show. Add a title, a text, an image or a button.',
    );
  }

  final tappable = <Map<String, dynamic>>[];
  for (final (name, button) in [
    ('primaryCta', primary),
    ('secondaryCta', secondary),
  ]) {
    if (button == null) continue;
    if (_checkButton(found, button, name, style, path)) tappable.add(button);
  }

  if (layout == 'fullscreen' && !closeButton) {
    if (tappable.isEmpty) {
      found.warn(
        'no_way_to_close',
        path,
        'People cannot leave this full screen: the close button is off and '
            'there is no button to tap. Turn showCloseButton on or add a '
            'button that closes.',
      );
    } else if (tappable.every(
      (b) => (b['action'] ?? 'close') != 'close' && _blank(b['url']),
    )) {
      found.warn(
        'no_clear_way_to_close',
        path,
        'The only way to leave this full screen is a button that leads '
            'nowhere. Turn showCloseButton on or add a button that closes.',
      );
    }
  }

  for (final (name, drawn, instead) in [
    ('backgroundColor', primary, 'style.backgroundColor for the background'),
    ('textColor', primary ?? secondary, 'style.titleStyle and bodyStyle'),
  ]) {
    if (drawn != null || _blank(content[name])) continue;
    found.noEffect(
      '$path.$name',
      'This color is only used for buttons, and there is none to color. Use '
          '$instead.',
    );
  }
  _checkStyle(found, style, layout as String, '$path.style');
  return tappable.isNotEmpty;
}

void _checkImage(
  _Findings found,
  Map<String, dynamic> content,
  String path, {
  required bool imageOnly,
}) {
  final imageUrl = content['imageUrl'] as String? ?? '';
  if (_isUnsafeAddress(imageUrl)) {
    found.error(
      'unsafe_address',
      '$path.imageUrl',
      'Apps refuse an image address that starts with javascript:, data:, '
          'vbscript: or file:, because it can run code or read files on the '
          'phone. Use a web address that starts with https://, or the name of '
          'an image in your app, such as assets/sale.png.',
    );
    return;
  }
  if (imageUrl.isEmpty) {
    if (!imageOnly) return;
    found.warn(
      'image_missing',
      '$path.imageUrl',
      'This layout shows only an image, and there is none, so apps skip the '
          'message for people who get this variant. Apps with version 0.2.0 or '
          'older of the package even count it as shown and closed, so it may '
          'never come back for them. Add an image address or choose another '
          'layout.',
    );
    return;
  }
  final file = imageUrl.split(RegExp('[?#]')).first.toLowerCase();
  if (file.endsWith('.webm')) {
    found.warn(
      'image_is_video',
      '$path.imageUrl',
      'A .webm file is a video and cannot be shown. Use a PNG, JPEG, WebP, '
          'GIF or SVG image.',
    );
  } else if (file.endsWith('.svg') && file.length != imageUrl.length) {
    found.warn(
      'svg_not_recognized',
      '$path.imageUrl',
      'Apps with version 0.3.0 or older of the package only recognize an SVG '
          'image when its address ends with .svg. Remove everything after '
          '.svg.',
    );
  }
}

void _checkImageOnly(
  _Findings found,
  Map<String, dynamic> content,
  Map<String, dynamic> style,
  String path,
) {
  const usedStyles = {'imageFit', 'imageHeight', 'imageWidth'};
  final buttonStyle = (content['primaryCta'] as Map?)?['style'];
  // `title` still reaches analytics and `showCloseButton` has its own check.
  final unused = [
    for (final name in ['body', 'secondaryCta', 'backgroundColor', 'textColor'])
      if (!_blank(content[name])) name,
    for (final name in messageStyleFields.fields.keys)
      if (!usedStyles.contains(name) &&
          name != 'showCloseButton' &&
          style[name] != null)
        'style.$name',
    if (buttonStyle != null) 'primaryCta.style',
  ];
  if (unused.isEmpty) return;
  found.noEffect(
    path,
    'The image-only layout shows just the image and ignores: '
    '${unused.join(', ')}. Remove them or choose another layout.',
  );
}

/// Returns whether the button can be tapped.
bool _checkButton(
  _Findings found,
  Map<String, dynamic> button,
  String name,
  Map<String, dynamic> style,
  String path,
) {
  final buttonPath = '$path.$name';
  if ((button['label'] as String? ?? '').trim().isEmpty) {
    found.warn(
      'label_missing',
      '$buttonPath.label',
      'This button has no text on it. Say what it does, such as "Open" or '
          '"Close".',
    );
  }
  _checkAddress(found, button, buttonPath);

  // The package uses one of the two styles whole and never mixes them.
  final own = button['style'] as Map<String, dynamic>?;
  final shared = style['${name}Style'] as Map<String, dynamic>?;
  if (own != null && shared != null && !jsonEquals(own, shared)) {
    found.noEffect(
      '$path.style.${name}Style',
      'This is ignored because the button has its own style. Put everything '
          'in $name.style.',
    );
  }
  final used = own ?? shared ?? const {};
  final usedPath = own != null
      ? '$buttonPath.style'
      : '$path.style.${name}Style';

  for (final (field, winner, winning) in [
    ('minimumSize', 'ctaMinimumSize', style['ctaMinimumSize']),
    ('borderRadius', 'ctaBorderRadius', style['ctaBorderRadius']),
  ]) {
    final mine = used[field];
    if (mine == null || winning == null || jsonEquals(mine, winning)) continue;
    found.noEffect(
      '$usedPath.$field',
      'This is ignored: buttons always follow content.style.$winner. Set it '
          'there instead.',
    );
  }
  if (name == 'secondaryCta') {
    for (final field in ['backgroundColor', 'elevation']) {
      if (_blank(used[field])) continue;
      found.noEffect(
        '$usedPath.$field',
        'The second button is always plain text, so $field has no effect. Use '
            'it on the main button.',
      );
    }
  }
  if (used['iconAlignment'] != null) {
    found.noEffect(
      '$usedPath.iconAlignment',
      'This has no effect, because a message cannot give a button an icon.',
    );
  }
  if (used['enabled'] != false) return true;
  found.warn(
    'button_disabled',
    '$usedPath.enabled',
    'This button is switched off, so a tap does nothing. Switch it on or '
        'remove the button.',
  );
  return false;
}

void _checkAddress(_Findings found, Map<String, dynamic> button, String path) {
  final action = button['action'] ?? 'close';
  final url = button['url'] as String? ?? '';
  if (action == 'close') {
    if (url.isEmpty) return;
    found.noEffect(
      '$path.url',
      'The address is never opened, because the button only closes the '
          'message. Set the action to deep_link or external_url.',
    );
  } else if (url.isEmpty) {
    found.warn(
      'url_missing',
      '$path.url',
      'This button has nothing to open. Add an address, or set the action to '
          'close.',
    );
  } else if (action == 'external_url' &&
      !RegExp(r'^https?://[^/\s]', caseSensitive: false).hasMatch(url)) {
    found.error(
      'url_not_web',
      '$path.url',
      'Apps open only web addresses here, and a web address starts with '
          'https://. To open a screen in your app, set the action to '
          'deep_link.',
    );
  } else if (action == 'deep_link' && _isUnsafeAddress(url)) {
    found.error(
      'unsafe_address',
      '$path.url',
      'Apps refuse an address that starts with javascript:, data:, vbscript: '
          'or file:, because it can run code or read files on the phone. Use '
          'a screen path, such as /sale, or your app\'s own address, such as '
          'myapp://sale.',
    );
  }
}

/// Whether [address] starts with a kind that runs code or reads files where
/// an app opens it. Like browsers, it ignores case, and spaces, tabs, line
/// breaks and other control characters, wherever they are.
bool _isUnsafeAddress(String address) {
  final bare = address
      .replaceAll(RegExp(r'[\s\x00-\x1f\x7f]'), '')
      .toLowerCase();
  final colon = bare.indexOf(':');
  return colon > 0 &&
      const {'javascript', 'data', 'vbscript', 'file'}.contains(
        bare.substring(0, colon),
      );
}

void _checkStyle(
  _Findings found,
  Map<String, dynamic> style,
  String layout,
  String path,
) {
  if (style['imageWidth'] != null) {
    found.noEffect(
      '$path.imageWidth',
      'Only the image-only layout uses the image width. Use imageHeight or '
          'padding here.',
    );
  }
  final align = style['crossAxisAlignment'];
  if (layout == 'modal' && align != null && align != 'center') {
    found.noEffect(
      '$path.crossAxisAlignment',
      'A modal always centers its content. Use textAlign, or choose another '
          'layout.',
    );
  } else if (layout != 'modal' && align == 'baseline') {
    found.warn(
      'baseline_breaks',
      '$path.crossAxisAlignment',
      'Apps with version 0.2.0 or older of the package cannot draw this '
          'message. Use start instead: it looks the same.',
    );
  }

  final corner = switch ((style['closeButtonAlignment'] as Map?)?['named']) {
    'top_center' || 'center' || 'center_right' => 'top right',
    'center_left' => 'top left',
    'bottom_center' => 'bottom right',
    _ => null,
  };
  if (corner != null) {
    found.warn(
      'close_button_corner',
      '$path.closeButtonAlignment.named',
      'The close button always sits in a corner, so it appears at the $corner. '
          'Choose one of the four corners.',
    );
  }
}

/// A point in time that does not depend on where this code runs.
DateTime? _instant(Object? value) {
  if (value is! String) return null;
  final date = DateTime.parse(value);
  if (date.isUtc) return date;
  return DateTime.tryParse('${value}Z') ?? DateTime.parse('${value}T00Z');
}

/// How the package reads a whole number.
int _whole(Object? value, int missing) =>
    value is num ? value.toInt() : missing;

bool _blank(Object? value) => value == null || value == '';

List<String> _texts(Object? value) => value is List ? value.cast() : const [];

/// Same reading as the package: cut at the first - or +, count anything that
/// is not a number as 0.
List<int> _versionParts(String version) => [
  for (final part in version.split(RegExp('[-+]')).first.split('.'))
    int.tryParse(part) ?? 0,
];

int _compareVersions(String a, String b) {
  final left = _versionParts(a);
  final right = _versionParts(b);
  for (var i = 0; i < left.length || i < right.length; i++) {
    final difference =
        (i < left.length ? left[i] : 0) - (i < right.length ? right[i] : 0);
    if (difference != 0) return difference;
  }
  return 0;
}
