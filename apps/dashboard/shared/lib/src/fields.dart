/// What the package's generated parser accepts for one field. A JSON null is
/// fine for every field except `id`, and unknown fields are ignored.
sealed class FieldType {
  const FieldType();
}

/// Any text.
class TextType extends FieldType {
  const TextType();
}

/// Text the package reads as `#RRGGBB` or `#AARRGGBB`, and ignores otherwise.
class ColorType extends FieldType {
  const ColorType();
}

/// Text that `DateTime.parse` can read.
class DateType extends FieldType {
  const DateType();
}

class BoolType extends FieldType {
  const BoolType();
}

class NumberType extends FieldType {
  const NumberType({this.canBeNegative = false});

  /// A size below 0 never helps, and Flutter fails on many of them.
  final bool canBeNegative;
}

/// Any number, but the package cuts off everything after the decimal point.
class WholeNumberType extends FieldType {
  const WholeNumberType();
}

/// One of a fixed set of texts.
class ChoiceType extends FieldType {
  const ChoiceType(this.values);

  final List<String> values;
}

class TextListType extends FieldType {
  const TextListType();
}

/// An object whose keys and values are up to the author.
class FreeObjectType extends FieldType {
  const FreeObjectType();
}

class ObjectType extends FieldType {
  const ObjectType(this.fields, {this.precedence = const []});

  final Map<String, FieldType> fields;

  /// Groups of fields that rule each other out. The first group with a value
  /// wins, and the package ignores the fields of the later groups.
  final List<List<String>> precedence;
}

class ObjectListType extends FieldType {
  const ObjectListType(this.item);

  final ObjectType item;
}

const _text = TextType();
const _color = ColorType();
const _size = NumberType();
const _number = NumberType(canBeNegative: true);

const _edgeInsets = ObjectType(
  {
    'all': _size,
    'horizontal': _size,
    'vertical': _size,
    'left': _size,
    'top': _size,
    'right': _size,
    'bottom': _size,
  },
  precedence: [
    ['all'],
    ['horizontal', 'vertical'],
    ['left', 'top', 'right', 'bottom'],
  ],
);

const _boxSize = ObjectType({'width': _size, 'height': _size});

const _borderRadius = ObjectType(
  {
    'all': _size,
    'topLeft': _size,
    'topRight': _size,
    'bottomLeft': _size,
    'bottomRight': _size,
  },
  precedence: [
    ['all'],
    ['topLeft', 'topRight', 'bottomLeft', 'bottomRight'],
  ],
);

const _alignment = ObjectType(
  {
    'named': ChoiceType([
      'top_left',
      'top_center',
      'top_right',
      'center_left',
      'center',
      'center_right',
      'bottom_left',
      'bottom_center',
      'bottom_right',
    ]),
    'x': _number,
    'y': _number,
  },
  precedence: [
    ['named'],
    ['x', 'y'],
  ],
);

const _textStyle = ObjectType({
  'color': _color,
  'fontSize': _size,
  'fontWeight': ChoiceType([
    'w100',
    'w200',
    'w300',
    'w400',
    'w500',
    'w600',
    'w700',
    'w800',
    'w900',
    'normal',
    'bold',
  ]),
  'fontStyle': ChoiceType(['normal', 'italic']),
  'letterSpacing': _number,
  'wordSpacing': _number,
  'height': _size,
  'fontFamily': _text,
});

const _buttonStyle = ObjectType({
  'backgroundColor': _color,
  'foregroundColor': _color,
  'overlayColor': _color,
  'textStyle': _textStyle,
  'padding': _edgeInsets,
  'minimumSize': _boxSize,
  'borderRadius': _borderRadius,
  'border': ObjectType({'color': _color, 'width': _size}),
  'elevation': _size,
  'iconAlignment': ChoiceType(['start', 'end']),
  'enabled': BoolType(),
});

const _button = ObjectType({
  'label': _text,
  'action': ChoiceType(['close', 'deep_link', 'external_url']),
  'url': _text,
  'style': _buttonStyle,
});

/// The fields of `variants[].content.style`.
const messageStyleFields = ObjectType({
  'padding': _edgeInsets,
  'imageBottomSpacing': _size,
  'titleBottomSpacing': _size,
  'bodyBottomSpacing': _size,
  'primaryCtaBottomSpacing': _size,
  'crossAxisAlignment': ChoiceType([
    'start',
    'end',
    'center',
    'stretch',
    'baseline',
  ]),
  'textAlign': ChoiceType([
    'left',
    'right',
    'center',
    'justify',
    'start',
    'end',
  ]),
  'scrollable': BoolType(),
  'backgroundColor': _color,
  'titleStyle': _textStyle,
  'bodyStyle': _textStyle,
  'imageFit': ChoiceType([
    'fill',
    'contain',
    'cover',
    'fit_width',
    'fit_height',
    'none',
    'scale_down',
  ]),
  'imageHeight': _size,
  'imageWidth': _size,
  'imageBorderRadius': _borderRadius,
  'showCloseButton': BoolType(),
  'closeIconColor': _color,
  'closeButtonBackgroundColor': _color,
  'closeButtonAlignment': _alignment,
  'closeButtonTooltip': _text,
  'primaryCtaStyle': _buttonStyle,
  'secondaryCtaStyle': _buttonStyle,
  'ctaMinimumSize': _boxSize,
  'ctaBorderRadius': _borderRadius,
});

/// Every field of one message. The app's parity tests compare this table with
/// the real package, so a field added there fails a test here.
const messageFields = ObjectType({
  'id': _text,
  'enabled': BoolType(),
  'layout': ChoiceType([
    'modal',
    'bottom_sheet',
    'fullscreen',
    'image_only_modal',
  ]),
  'startAt': DateType(),
  'endAt': DateType(),
  'trigger': ObjectType({
    'type': ChoiceType(['on_launch', 'on_route', 'on_event']),
    'routePath': _text,
    'eventName': _text,
    'eventParamsMatch': FreeObjectType(),
    'delayMs': WholeNumberType(),
  }),
  'targeting': ObjectType({
    'platforms': TextListType(),
    'envs': TextListType(),
    'minAppVersion': _text,
    'maxAppVersion': _text,
    'organizations': TextListType(),
    'excludeOrganizations': TextListType(),
    'roles': TextListType(),
    'allowUserIds': TextListType(),
    'denyUserIds': TextListType(),
    'rules': ObjectListType(
      ObjectType({
        'attribute': _text,
        'op': ChoiceType([
          'any_of',
          'none_of',
          'at_least',
          'at_most',
          'is_set',
          'is_not_set',
        ]),
        'values': TextListType(),
      }),
    ),
  }),
  'frequency': ObjectType({
    'maxImpressions': WholeNumberType(),
    'dismissBehavior': ChoiceType(['do_not_show_again', 'allow_retry']),
  }),
  'variants': ObjectListType(
    ObjectType({
      'weight': WholeNumberType(),
      'content': ObjectType({
        'title': _text,
        'body': _text,
        'imageUrl': _text,
        'primaryCta': _button,
        'secondaryCta': _button,
        'backgroundColor': _color,
        'textColor': _color,
        'style': messageStyleFields,
      }),
    }),
  ),
  'showCloseButton': BoolType(),
});
