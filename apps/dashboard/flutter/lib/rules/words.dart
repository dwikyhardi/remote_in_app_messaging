import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

import 'json_text.dart';

/// What the form says about one field. Its type and its allowed values come
/// from [messageFields].
class FieldWords {
  const FieldWords(
    this.label, {
    this.hint,
    this.help,
    this.choices = const {},
    this.suggestions = const [],
    this.lines = 1,
    this.short = false,
    this.fields = const {},
  });

  final String label;

  /// What happens when the field is empty.
  final String? hint;
  final String? help;

  /// Plain words for allowed values.
  final Map<String, String> choices;
  final List<String> suggestions;
  final int lines;

  /// Needs only a narrow box.
  final bool short;

  /// The fields of an object, or of the objects in a list.
  final Map<String, FieldWords> fields;

  String choice(String value) {
    if (choices[value] case final words?) return words;
    if (RegExp(r'^w\d').hasMatch(value)) return 'Weight ${value.substring(1)}';
    final words = value.replaceAll('_', ' ');
    return words[0].toUpperCase() + words.substring(1);
  }
}

const _edges = {
  'all': FieldWords('All sides'),
  'horizontal': FieldWords('Left and right'),
  'vertical': FieldWords('Top and bottom'),
  'left': FieldWords('Left'),
  'top': FieldWords('Top'),
  'right': FieldWords('Right'),
  'bottom': FieldWords('Bottom'),
};
const _edgesHelp =
    '"All sides" wins over the other fields. "Left and right" and "Top and '
    'bottom" win over single sides.';

const _corners = {
  'all': FieldWords('All corners'),
  'topLeft': FieldWords('Top left'),
  'topRight': FieldWords('Top right'),
  'bottomLeft': FieldWords('Bottom left'),
  'bottomRight': FieldWords('Bottom right'),
};
const _cornersHelp = '"All corners" wins over single corners.';

const _size = {
  'width': FieldWords('Width', hint: 'As wide as it fits'),
  'height': FieldWords('Height', hint: '44'),
};

const _text = {
  'color': FieldWords('Text color', hint: 'App theme'),
  'fontSize': FieldWords('Text size', hint: 'App theme'),
  'fontWeight': FieldWords('Thickness', hint: 'app theme'),
  'fontStyle': FieldWords('Slant', hint: 'app theme'),
  'letterSpacing': FieldWords('Space between letters', hint: 'App theme'),
  'wordSpacing': FieldWords('Space between words', hint: 'App theme'),
  'height': FieldWords('Line height', hint: 'App theme, such as 1.4'),
  'fontFamily': FieldWords('Font name', hint: 'App theme'),
};

const _button = {
  'backgroundColor': FieldWords('Button color', hint: 'See Content'),
  'foregroundColor': FieldWords('Button text color', hint: 'See Content'),
  'overlayColor': FieldWords('Color while pressed', hint: 'App theme'),
  'textStyle': FieldWords('Text on the button', fields: _text),
  'padding': FieldWords(
    'Space inside the button',
    help: _edgesHelp,
    fields: _edges,
  ),
  'minimumSize': FieldWords('Smallest size', fields: _size),
  'borderRadius': FieldWords(
    'Rounded corners',
    help: _cornersHelp,
    fields: _corners,
  ),
  'border': FieldWords(
    'Border',
    fields: {
      'color': FieldWords('Border color', hint: 'Black'),
      'width': FieldWords('Border width', hint: '1'),
    },
  ),
  'elevation': FieldWords('Shadow', hint: 'App theme'),
  'iconAlignment': FieldWords('Icon side', hint: 'start'),
  'enabled': FieldWords('Can be tapped', hint: 'yes'),
};

const _style = {
  'padding': FieldWords(
    'Space around everything',
    help: 'Empty means 20 on all sides. $_edgesHelp',
    fields: _edges,
  ),
  'imageBottomSpacing': FieldWords('Space below the image', hint: '16'),
  'titleBottomSpacing': FieldWords('Space below the title', hint: '8'),
  'bodyBottomSpacing': FieldWords('Space below the text', hint: '16'),
  'primaryCtaBottomSpacing': FieldWords(
    'Space below the first button',
    hint: '8',
  ),
  'crossAxisAlignment': FieldWords('Position of the parts', hint: 'stretch'),
  'textAlign': FieldWords('Text alignment', hint: 'center'),
  'scrollable': FieldWords(
    'Can be scrolled',
    help: 'Not set means only on a full screen.',
  ),
  'backgroundColor': FieldWords('Message background', hint: 'App theme'),
  'titleStyle': FieldWords('Title text', fields: _text),
  'bodyStyle': FieldWords('Text below the title', fields: _text),
  'imageFit': FieldWords(
    'How the image fills its box',
    help: 'Not set means cover, or contain for "Image only".',
  ),
  'imageHeight': FieldWords('Image height', hint: 'Its own height'),
  'imageWidth': FieldWords('Image width', hint: 'Its own width'),
  'imageBorderRadius': FieldWords(
    'Rounded image corners',
    help: 'Empty means square corners. $_cornersHelp',
    fields: _corners,
  ),
  'showCloseButton': FieldWords(
    'Close button of this variant',
    hint: 'yes',
    help: 'No hides it for this variant only.',
  ),
  'closeIconColor': FieldWords(
    'Color of the ×',
    hint: 'White on an image',
  ),
  'closeButtonBackgroundColor': FieldWords(
    'Circle behind the ×',
    hint: 'Dark on an image',
  ),
  'closeButtonAlignment': FieldWords(
    'Place of the close button',
    help: 'Empty means top right. "Corner" wins over the two numbers.',
    fields: {
      'named': FieldWords('Corner', hint: 'top right'),
      'x': FieldWords('Left to right', hint: '-1 to 1'),
      'y': FieldWords('Top to bottom', hint: '-1 to 1'),
    },
  ),
  'closeButtonTooltip': FieldWords(
    'Name of the close button',
    hint: '"Close" in the phone\'s language',
  ),
  'primaryCtaStyle': FieldWords('First button', fields: _button),
  'secondaryCtaStyle': FieldWords('Second button', fields: _button),
  'ctaMinimumSize': FieldWords(
    'Smallest size of every button',
    help: 'Empty means as wide as the message and 44 high.',
    fields: _size,
  ),
  'ctaBorderRadius': FieldWords(
    'Rounded corners of every button',
    help: _cornersHelp,
    fields: _corners,
  ),
};

const _cta = {
  'label': FieldWords('Text on the button'),
  'action': FieldWords(
    'What a tap does',
    hint: 'closes the message',
    choices: {
      'close': 'Closes the message',
      'deep_link': 'Opens a screen in your app',
      'external_url': 'Opens a web page',
    },
  ),
  'url': FieldWords(
    'Address to open',
    help: 'Such as /card for a screen, or https://example.com for a web page.',
  ),
  'style': FieldWords('Look of this button', fields: _button),
};

const messageWords = FieldWords(
  'Message',
  fields: {
    'id': FieldWords(
      'Id',
      help:
          'A short unique name, such as summer_sale. Apps remember by this id '
          'how often it was shown, so a new id starts from zero.',
    ),
    'enabled': FieldWords('The message is on'),
    'layout': FieldWords(
      'Layout',
      hint: 'box in the middle',
      choices: {
        'modal': 'Box in the middle (modal)',
        'bottom_sheet': 'Sheet at the bottom',
        'fullscreen': 'Full screen',
        'image_only_modal': 'Image only',
      },
    ),
    'showCloseButton': FieldWords('Show a close button (×)'),
    'startAt': FieldWords('Start', hint: 'Right away'),
    'endAt': FieldWords('End', hint: 'Never'),
    'trigger': FieldWords(
      'When it shows',
      fields: {
        'type': FieldWords(
          'Shows when',
          hint: 'the app starts',
          choices: {
            'on_launch': 'The app starts',
            'on_route': 'A screen opens',
            'on_event': 'The app reports an event',
          },
        ),
        'routePath': FieldWords(
          'Screen path',
          help: 'Exactly as your app names the screen, such as /home.',
        ),
        'eventName': FieldWords(
          'Event name',
          help: 'Exactly as your app sends it, such as order_paid.',
        ),
        'eventParamsMatch': FieldWords(
          'Only when the event has these details',
          help:
              'Every detail must be equal, and so must its type: the text '
              '"1" is not the number 1.',
        ),
        'delayMs': FieldWords('Wait first (milliseconds)', hint: '0'),
      },
    ),
    'targeting': FieldWords(
      'Who sees it',
      fields: {
        'platforms': FieldWords(
          'Phone systems',
          hint: 'All',
          suggestions: ['android', 'ios'],
        ),
        'envs': FieldWords(
          'App environments',
          hint: 'All',
          help: 'As your app reports them, such as production.',
        ),
        'minAppVersion': FieldWords(
          'Oldest app version',
          hint: 'Any',
          short: true,
        ),
        'maxAppVersion': FieldWords(
          'Newest app version',
          hint: 'Any',
          short: true,
        ),
        'organizations': FieldWords('Organizations', hint: 'All'),
        'excludeOrganizations': FieldWords(
          'Organizations that never see it',
          hint: 'None',
        ),
        'roles': FieldWords('Roles', hint: 'All'),
        'allowUserIds': FieldWords('Only these user ids', hint: 'All'),
        'denyUserIds': FieldWords(
          'User ids that never see it',
          hint: 'None',
        ),
        'rules': FieldWords(
          'Your own rules',
          help:
              'For anything else your app reports about a person, such as a '
              'plan, a city or a number of points. Use exactly the names and '
              'values your app reports: your developer knows them.',
          fields: {
            'attribute': FieldWords('What to compare', short: true),
            'op': FieldWords(
              'How',
              hint: 'is one of',
              short: true,
              choices: {
                'any_of': 'Is one of',
                'none_of': 'Is none of',
                'at_least': 'Is at least',
                'at_most': 'Is at most',
                'is_set': 'Has any value',
                'is_not_set': 'Has no value',
              },
            ),
            'values': FieldWords('Values'),
          },
        ),
      },
    ),
    'frequency': FieldWords(
      'How often',
      fields: {
        'maxImpressions': FieldWords(
          'Show at most (times)',
          hint: 'No limit',
        ),
        'dismissBehavior': FieldWords(
          'After someone closes it',
          hint: 'never show it again',
          choices: {
            'do_not_show_again': 'Never show it again',
            'allow_retry': 'It may show again',
          },
          help:
              'A tap on a button always stops the message. Apps with version '
              '0.4.0 or older of the package show it again after a tap.',
        ),
      },
    ),
    'variants': FieldWords(
      'Variants',
      fields: {
        'weight': FieldWords('Weight', hint: '1'),
        'content': FieldWords(
          'Content',
          fields: {
            'title': FieldWords('Title', lines: 2),
            'body': FieldWords('Text', lines: 4),
            'imageUrl': FieldWords(
              'Image address',
              help:
                  'A web address, or the path of a file inside your app, such '
                  'as assets/sale.png.',
            ),
            'primaryCta': FieldWords('First button', fields: _cta),
            'secondaryCta': FieldWords('Second button', fields: _cta),
            'backgroundColor': FieldWords(
              'Button color',
              hint: 'App theme',
              help: 'For the first button.',
            ),
            'textColor': FieldWords(
              'Button text color',
              hint: 'App theme',
              help: 'For both buttons.',
            ),
            'style': FieldWords('Look', fields: _style),
          },
        ),
      },
    ),
  },
);

/// The type and the words of the field at [path], or null when the package has
/// no such field.
(FieldType, FieldWords)? fieldAt(JsonPath path) {
  FieldType type = messageFields;
  var words = messageWords;
  for (final part in path) {
    if (type is ObjectListType) {
      if (part is! int) return null;
      type = type.item;
      continue;
    }
    final next = type is ObjectType ? type.fields[part] : null;
    final nextWords = words.fields[part];
    if (next == null || nextWords == null) return null;
    type = next;
    words = nextWords;
  }
  return (type, words);
}

/// The words of the form for an `Issue.path` or a changed value:
/// `frequency.maxImpressions` is `How often: show at most (times)`. A path the
/// form does not know stays as it is.
String fieldLabel(String path) {
  final parts = parsePath(path);
  final names = <String>[];
  for (final (i, part) in parts.indexed) {
    if (part is int) {
      if (i == 0) return path;
      final name = names.removeLast();
      names.add(i == 1 ? 'Variant ${part + 1}' : '$name, number ${part + 1}');
      continue;
    }
    final found = fieldAt(parts.sublist(0, i + 1));
    if (found == null) {
      // A name people made up, such as a detail of an event.
      final parent = fieldAt(parts.sublist(0, i))?.$1;
      if (parent is! FreeObjectType) return path;
      names.add('"${parts.skip(i).join('.')}"');
      break;
    }
    // "Variant 1: title" is clear without the word between them.
    final isBetween = part == 'content' && i < parts.length - 1;
    if (!isBetween) names.add(found.$2.label);
  }
  if (names.length < 2) return names.firstOrNull ?? path;
  final [first, ...rest] = names;
  final small = [
    for (final name in rest) name[0].toLowerCase() + name.substring(1),
  ];
  final last = small.removeLast();
  return '${[first, ...small].join(', ')}: $last';
}

/// Why a field of variant content does nothing for this message, or null. The
/// [field] is written as a path inside the content, such as
/// `style.imageWidth`.
String? whyNoEffect(String field, Map<String, dynamic> message, Object? data) {
  final content = data is Map ? data : const <String, dynamic>{};
  final layout = message['layout'] ?? 'modal';
  if (field == 'style.showCloseButton' && message['showCloseButton'] == false) {
    return 'No effect: the close button is off, see Basics.';
  }
  if (layout == 'image_only_modal') {
    const used = {
      'imageUrl',
      'primaryCta',
      'primaryCta.action',
      'primaryCta.url',
      'style.imageFit',
      'style.imageHeight',
      'style.imageWidth',
      'style.showCloseButton',
    };
    return used.contains(field)
        ? null
        : 'Not shown: this layout is only an image.';
  }
  bool has(JsonPath path) => getAt(content, path) != null;
  final own = RegExp(r'^(primary|secondary)Cta\.style\.(\w+)$');
  final shared = RegExp(r'^style\.(primary|secondary)CtaStyle\.(\w+)$');
  final match = own.firstMatch(field) ?? shared.firstMatch(field);
  if (match != null) {
    switch (match[2]) {
      case 'iconAlignment':
        return 'No effect: a message cannot give a button an icon.';
      case 'minimumSize' when has(['style', 'ctaMinimumSize']):
        return 'No effect: buttons follow "Smallest size of every button".';
      case 'borderRadius' when has(['style', 'ctaBorderRadius']):
        return 'No effect: buttons follow "Rounded corners of every button".';
      case 'backgroundColor' || 'elevation' when match[1] == 'secondary':
        return 'No effect: the second button is always plain text.';
    }
    return null;
  }
  final hasButton = has(['primaryCta']) || has(['secondaryCta']);
  return switch (field) {
    'backgroundColor' when !has(['primaryCta']) =>
      'Only colors the first button, and there is none.',
    'textColor' when !hasButton => 'Only colors buttons, and there is none.',
    'style.imageWidth' => 'Only the "Image only" layout uses the width.',
    'style.crossAxisAlignment' when layout == 'modal' =>
      'No effect: this layout always centers its parts.',
    'style.closeIconColor' ||
    'style.closeButtonBackgroundColor' ||
    'style.closeButtonAlignment' ||
    'style.closeButtonTooltip' when message['showCloseButton'] == false =>
      'No effect: the close button is off, see Basics.',
    'style.closeIconColor' ||
    'style.closeButtonBackgroundColor' ||
    'style.closeButtonAlignment' ||
    'style.closeButtonTooltip'
        when getAt(content, ['style', 'showCloseButton']) == false =>
      'No effect: the close button of this variant is off.',
    'style.primaryCtaStyle' when has(['primaryCta', 'style']) =>
      'Not used: the first button has a look of its own.',
    'style.secondaryCtaStyle' when has(['secondaryCta', 'style']) =>
      'Not used: the second button has a look of its own.',
    _ => null,
  };
}
