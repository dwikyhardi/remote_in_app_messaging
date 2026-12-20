import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart'
    show parseIamColor;

import 'color_picker.dart';
import 'raw_json.dart';

/// Gives the new value, or null when the field became empty.
typedef OnEdited<T> = void Function(T? value);

/// Gives input that cannot be part of the message. The editor keeps it, hands
/// it back as `unused` when the field is built again, and does not save until
/// it is gone.
typedef OnUnused = void Function(Object input);

InputDecoration fieldDecoration(String label, {String? hint, Widget? suffix}) =>
    InputDecoration(
      labelText: label,
      hintText: hint == null ? null : 'Empty: $hint',
      // Keeps the hint, which names the default, visible.
      floatingLabelBehavior: FloatingLabelBehavior.always,
      suffixIcon: suffix,
    );

class PlainTextInput extends StatelessWidget {
  const PlainTextInput({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.lines = 1,
    super.key,
  });

  final String label;
  final String? hint;
  final String? value;
  final int lines;
  final OnEdited<String> onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: value,
    minLines: lines,
    maxLines: lines == 1 ? 1 : null,
    decoration: fieldDecoration(label, hint: hint),
    onChanged: (text) => onChanged(text.isEmpty ? null : text),
  );
}

class NumberInput extends StatelessWidget {
  const NumberInput({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onUnused,
    this.unused,
    this.hint,
    this.whole = false,
    this.canBeEmpty = true,
    super.key,
  });

  final String label;
  final String? hint;
  final num? value;
  final bool whole;
  final bool canBeEmpty;
  final OnEdited<num> onChanged;

  /// Text that is not a number.
  final String? unused;
  final OnUnused onUnused;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: unused ?? (value == null ? null : numberText(value!)),
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    decoration: fieldDecoration(
      label,
      hint: hint,
    ).copyWith(errorMaxLines: 4),
    autovalidateMode: unused == null
        ? AutovalidateMode.onUserInteraction
        : AutovalidateMode.always,
    validator: (text) {
      if (text!.isEmpty && canBeEmpty ||
          parseNumber(text, whole: whole) != null) {
        return null;
      }
      return 'Not a ${whole ? 'whole ' : ''}number apps can read, so it is not '
          'used. '
          '${value == null ? 'The field counts as empty.' : 'The value stays '
                    '${numberText(value!)}.'}';
    },
    onChanged: (text) {
      final number = parseNumber(text, whole: whole);
      number != null || text.isEmpty && canBeEmpty
          ? onChanged(number)
          : onUnused(text);
    },
  );
}

/// One value out of [choices], or nothing.
class ChoiceInput extends StatelessWidget {
  const ChoiceInput({
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.hint,
    super.key,
  });

  final String label;
  final String? hint;

  /// May be a value that is not allowed; it is then shown as such.
  final Object? value;
  final Map<Object, String> choices;
  final OnEdited<Object> onChanged;

  @override
  Widget build(BuildContext context) {
    DropdownMenuItem<Object?> item(Object? value, String text) =>
        DropdownMenuItem(
          value: value,
          child: Text(text, overflow: TextOverflow.ellipsis),
        );

    return DropdownButtonFormField<Object?>(
      initialValue: value,
      isExpanded: true,
      decoration: fieldDecoration(label),
      items: [
        item(null, hint == null ? 'Not set' : 'Not set: $hint'),
        for (final MapEntry(:key, :value) in choices.entries) item(key, value),
        if (value != null && !choices.containsKey(value))
          item(value, '${jsonText(value)} (not allowed)'),
      ],
      onChanged: onChanged,
    );
  }
}

/// A list of texts as removable chips. Text that is typed but not added yet
/// already counts, so saving cannot lose it.
class ListInput extends StatefulWidget {
  const ListInput({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.suggestions = const [],
    super.key,
  });

  final String label;
  final String? hint;
  final List<String> suggestions;

  /// Items that are no text are shown and can only be removed.
  final List<dynamic> value;
  final OnEdited<List<dynamic>> onChanged;

  @override
  State<ListInput> createState() => _ListInputState();
}

class _ListInputState extends State<ListInput> {
  late final List<dynamic> _items = [...widget.value];
  final _typed = TextEditingController();
  late final _focus = FocusNode()..addListener(_onFocus);

  void _onFocus() {
    if (!_focus.hasFocus && _typed.text.trim().isNotEmpty) _add();
  }

  @override
  void dispose() {
    _typed.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {});
    final typed = _typed.text.trim();
    final all = [
      ..._items,
      if (typed.isNotEmpty && !_items.contains(typed)) typed,
    ];
    widget.onChanged(all.isEmpty ? null : all);
  }

  void _add() {
    final typed = _typed.text.trim();
    if (typed.isNotEmpty && !_items.contains(typed)) _items.add(typed);
    _typed.clear();
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        TextField(
          controller: _typed,
          focusNode: _focus,
          // "Done" ends the text session. A browser then loses the next keys,
          // although the field still shows its cursor.
          textInputAction: TextInputAction.none,
          decoration: fieldDecoration(
            widget.label,
            hint: _items.isEmpty ? widget.hint : null,
            suffix: IconButton(
              tooltip: 'Add to ${widget.label}',
              icon: const Icon(Icons.add),
              onPressed: _add,
            ),
          ),
          onChanged: (_) => _changed(),
          onSubmitted: (_) {
            _add();
            _focus.requestFocus();
          },
        ),
        if (_items.isNotEmpty || widget.suggestions.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, item) in _items.indexed)
                InputChip(
                  label: Text(item is String ? item : '${jsonText(item)} ⚠'),
                  side: item is String ? null : BorderSide(color: colors.error),
                  deleteButtonTooltipMessage: 'Remove $item',
                  onDeleted: () {
                    _items.removeAt(i);
                    _changed();
                  },
                ),
              for (final text in widget.suggestions)
                if (!_items.contains(text))
                  ActionChip(
                    avatar: const Icon(Icons.add),
                    label: Text(text),
                    onPressed: () {
                      _items.add(text);
                      _changed();
                    },
                  ),
            ],
          ),
      ],
    );
  }
}

/// A point in time, picked in the time zone of this browser and written in
/// UTC. A stored text stays as it is until another time is picked.
class DateInput extends StatelessWidget {
  const DateInput({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.isEnd = false,
    super.key,
  });

  final String label;
  final String? hint;
  final String? value;

  /// Starts the clock at the end of the day instead of at its beginning.
  final bool isEnd;
  final OnEdited<String> onChanged;

  Future<void> _pick(BuildContext context) async {
    final stored = DateTime.tryParse(value ?? '')?.toLocal();
    final first = DateTime(2000);
    final last = DateTime(2100, 12, 31);
    final start = stored ?? DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: start.isBefore(first) || start.isAfter(last)
          ? DateTime.now()
          : start,
      firstDate: first,
      lastDate: last,
      helpText: label,
    );
    if (day == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: stored != null
          ? TimeOfDay.fromDateTime(stored)
          : isEnd
          ? const TimeOfDay(hour: 23, minute: 59)
          : const TimeOfDay(hour: 0, minute: 0),
      helpText: label,
    );
    if (time == null) return;
    final picked = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    onChanged(
      picked.toUtc().toIso8601String().replaceFirst(RegExp(r'\.0+Z$'), 'Z'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    return InputDecorator(
      decoration: fieldDecoration(label),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(value == null ? 'Empty: $hint' : describeDate(value)),
          TextButton(
            onPressed: () => _pick(context),
            child: Text(
              value == null ? 'Choose' : 'Change',
              semanticsLabel: '${value == null ? 'Choose' : 'Change'} $label',
            ),
          ),
          if (value != null)
            TextButton(
              onPressed: () => onChanged(null),
              child: Text('Clear', semanticsLabel: 'Clear $label'),
            ),
        ],
      ),
    );
  }
}

/// Such as `2026-01-31 16:00 (WIB, UTC+07:00)`.
String describeDate(String stored) {
  final date = DateTime.tryParse(stored);
  if (date == null) return stored;
  if (!date.isUtc) return '${_clock(date)}, in the time zone of each phone';
  final local = date.toLocal();
  final offset = local.timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  final sign = offset.isNegative ? '-' : '+';
  return '${_clock(local)} (${local.timeZoneName}, UTC$sign'
      '${_two(minutes ~/ 60)}:${_two(minutes % 60)})';
}

String _clock(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${_two(date.month)}-'
    '${_two(date.day)} ${_two(date.hour)}:${_two(date.minute)}'
    '${date.second == 0 ? '' : ':${_two(date.second)}'}';

String _two(int number) => number.toString().padLeft(2, '0');

class ColorInput extends StatefulWidget {
  const ColorInput({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    super.key,
  });

  final String label;
  final String? hint;
  final String? value;
  final OnEdited<String> onChanged;

  @override
  State<ColorInput> createState() => _ColorInputState();
}

class _ColorInputState extends State<ColorInput> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await showColorPicker(
      context,
      title: widget.label,
      color: parseIamColor(_text.text),
      keepAlpha: _text.text.replaceFirst('#', '').trim().length == 8,
    );
    if (picked == null || !mounted) return;
    setState(() => _text.text = picked);
    widget.onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    inputFormatters: [LengthLimitingTextInputFormatter(40)],
    decoration: fieldDecoration(
      widget.label,
      hint: widget.hint,
      suffix: IconButton(
        tooltip: 'Pick ${widget.label}',
        icon: ColorSwatchBox(parseIamColor(_text.text)),
        onPressed: _pick,
      ),
    ),
    onChanged: (text) {
      setState(() {});
      widget.onChanged(text.isEmpty ? null : text);
    },
  );
}

enum _Kind {
  text('Text'),
  number('Number'),
  yesNo('True or false'),
  empty('Empty'),
  nested('Nested');

  _Kind(this.label);

  final String label;

  static _Kind of(Object? value) => switch (value) {
    String() => text,
    num() => number,
    bool() => yesNo,
    null => empty,
    _ => nested,
  };
}

class _Param {
  _Param(this.name, this.value, {this.canBeNameless = false});

  String name;
  Object? value;

  /// Text in the value that is not a number.
  String? unused;
  final bool canBeNameless;
  final key = UniqueKey();
}

/// Free names with a text, number, true/false or empty value.
class ParamsInput extends StatefulWidget {
  const ParamsInput({
    required this.value,
    required this.onChanged,
    required this.onUnused,
    this.unused,
    super.key,
  });

  final Map<dynamic, dynamic> value;
  final OnEdited<Map<String, dynamic>> onChanged;

  /// All rows, when one of them is not part of the message.
  final Object? unused;
  final OnUnused onUnused;

  @override
  State<ParamsInput> createState() => _ParamsInputState();
}

class _ParamsInputState extends State<ParamsInput> {
  late final List<_Param> _rows = switch (widget.unused) {
    final List<_Param> rows => rows,
    _ => [
      for (final MapEntry(:key, :value) in widget.value.entries)
        _Param('$key', value, canBeNameless: key == ''),
    ],
  };

  /// Why a row is not part of the message yet.
  String? _problem(_Param row) {
    if (row.name.isEmpty && !row.canBeNameless) {
      return 'Give this detail a name. Until then it is left out.';
    }
    final first = _rows.firstWhere((other) => other.name == row.name);
    return first == row
        ? null
        : 'This name is already used above, so this detail is left out.';
  }

  void _changed() {
    setState(() {});
    final map = <String, dynamic>{
      for (final row in _rows)
        if (_problem(row) == null) row.name: row.value,
    };
    widget.onChanged(map.isEmpty ? null : map);
    if (_rows.any((row) => row.unused != null || _problem(row) != null)) {
      widget.onUnused(_rows);
    }
  }

  void _changeKind(_Param row, _Kind kind) {
    final value = row.value;
    row
      ..unused = null
      ..value = switch (kind) {
        _Kind.text => switch (value) {
          null => '',
          num() => numberText(value),
          _ => '$value',
        },
        _Kind.number => parseNumber('$value') ?? 0,
        _Kind.yesNo => value != 'false',
        _ => null,
      };
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        for (final (i, row) in _rows.indexed)
          Column(
            key: row.key,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ..._inputs(i + 1, row),
                  IconButton(
                    tooltip: 'Remove detail ${i + 1}',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      _rows.remove(row);
                      _changed();
                    },
                  ),
                ],
              ),
              if (_problem(row) case final problem?)
                Text(problem, style: TextStyle(color: colors.error)),
            ],
          ),
        TextButton.icon(
          onPressed: () {
            setState(() => _rows.add(_Param('', '')));
            widget.onUnused(_rows);
          },
          icon: const Icon(Icons.add),
          label: const Text('Add a detail'),
        ),
      ],
    );
  }

  List<Widget> _inputs(int number, _Param row) {
    final kind = _Kind.of(row.value);
    if (kind == _Kind.nested) {
      return [
        Text(
          '"${row.name}" is ${jsonText(row.value)}. Apps cannot compare '
          'this, so the message never shows. It can only be removed here.',
        ),
      ];
    }
    return [
      SizedBox(
        width: 200,
        child: PlainTextInput(
          label: 'Name $number',
          value: row.name,
          onChanged: (text) {
            row.name = text ?? '';
            _changed();
          },
        ),
      ),
      SizedBox(
        width: 180,
        child: DropdownButtonFormField<_Kind>(
          initialValue: kind,
          isExpanded: true,
          decoration: fieldDecoration('Type $number'),
          items: [
            for (final kind in _Kind.values)
              if (kind != _Kind.nested)
                DropdownMenuItem(
                  value: kind,
                  child: Text(kind.label, overflow: TextOverflow.ellipsis),
                ),
          ],
          onChanged: (kind) => _changeKind(row, kind!),
        ),
      ),
      if (kind != _Kind.empty)
        SizedBox(
          width: 200,
          child: switch (row.value) {
            final bool value => _TrueOrFalse(
              label: 'Value $number',
              value: value,
              onChanged: (value) {
                row.value = value;
                _changed();
              },
            ),
            final num value => NumberInput(
              key: const ValueKey(_Kind.number),
              label: 'Value $number',
              value: value,
              canBeEmpty: false,
              onChanged: (value) {
                row
                  ..value = value
                  ..unused = null;
                _changed();
              },
              unused: row.unused,
              onUnused: (text) {
                row.unused = text as String;
                _changed();
              },
            ),
            final value => PlainTextInput(
              key: const ValueKey(_Kind.text),
              label: 'Value $number',
              value: value as String?,
              onChanged: (text) {
                row.value = text ?? '';
                _changed();
              },
            ),
          },
        ),
    ];
  }
}

class _TrueOrFalse extends StatelessWidget {
  const _TrueOrFalse({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<bool>(
    initialValue: value,
    isExpanded: true,
    decoration: fieldDecoration(label),
    items: const [
      DropdownMenuItem(value: true, child: Text('True')),
      DropdownMenuItem(value: false, child: Text('False')),
    ],
    onChanged: (value) => onChanged(value!),
  );
}
