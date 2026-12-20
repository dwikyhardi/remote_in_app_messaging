import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import '../preview/phone_preview.dart';
import '../widgets.dart';
import 'inputs.dart';
import 'leave_guard_stub.dart'
    if (dart.library.js_interop) 'leave_guard_web.dart';
import 'raw_json.dart';
import 'words.dart';

/// Edits one raw message. Keeps fields it does not know.
class MessageEditor extends StatefulWidget {
  const MessageEditor({
    required this.initial,
    required this.takenIds,
    required this.preview,
    required this.onSave,
    required this.onClose,
    this.publishedIds = const {},
    super.key,
  });

  final Map<String, dynamic> initial;

  /// Ids of the other messages in the same environment.
  final Set<String> takenIds;

  /// Ids of published messages that are no longer in the drafts.
  final Set<String> publishedIds;
  final PreviewController preview;

  /// Saves the draft. Throws with a readable `toString()` when it fails; the
  /// editor shows that text and keeps the changes.
  final Future<void> Function(Map<String, dynamic> json) onSave;

  /// Called after a save, or after the user agreed to drop changes.
  final VoidCallback onClose;

  @override
  State<MessageEditor> createState() => _MessageEditorState();
}

/// The parts of the look of one variant. Fields are paths inside the content.
const Map<String, List<String>> _look = {
  'Layout and background': [
    'style.backgroundColor',
    'style.crossAxisAlignment',
    'style.textAlign',
    'style.scrollable',
    'style.padding',
    'style.imageBottomSpacing',
    'style.titleBottomSpacing',
    'style.bodyBottomSpacing',
    'style.primaryCtaBottomSpacing',
  ],
  'Title text': ['style.titleStyle'],
  'Text below the title': ['style.bodyStyle'],
  'Image': [
    'style.imageFit',
    'style.imageHeight',
    'style.imageWidth',
    'style.imageBorderRadius',
  ],
  'Close button': [
    'style.closeIconColor',
    'style.closeButtonBackgroundColor',
    'style.closeButtonTooltip',
    'style.showCloseButton',
    'style.closeButtonAlignment',
  ],
  'Every button': ['style.ctaMinimumSize', 'style.ctaBorderRadius'],
  'First button': ['primaryCta.style'],
  'Second button': ['secondaryCta.style'],
  'First button, when it has no look of its own': ['style.primaryCtaStyle'],
  'Second button, when it has no look of its own': ['style.secondaryCtaStyle'],
};

const _advanced = 'Advanced: the message as JSON';

class _MessageEditorState extends State<MessageEditor> {
  late Map<String, dynamic> _doc = _copy(widget.initial);
  late final String _savedText = jsonText(widget.initial);

  static Map<String, dynamic> _copy(Map<String, dynamic> json) =>
      cloneJson(json)! as Map<String, dynamic>;

  /// Where each field is, by `Issue.path`.
  final Map<String, FocusNode> _places = {};
  final _open = <String>{};

  /// What the inputs hold that cannot be part of the message, by path.
  final _unused = <String, Object>{};
  final _scroll = ScrollController();

  late final _raw = TextEditingController(text: jsonText(_doc, pretty: true));
  late String _rawInSync = _raw.text;
  String? _rawProblem;

  /// Grows when values change behind the fields' back, so they start again.
  int _epoch = 0;
  int _variant = 0;
  List<Issue> _issues = const [];
  Map<String, dynamic>? _shown;
  bool _isSaving = false;
  bool _isDone = false;
  String? _saveProblem;
  late final void Function() _stopGuard;

  @override
  void initState() {
    super.initState();
    _stopGuard = guardPage(() => _hasChanges);
    HardwareKeyboard.instance.addHandler(_onKey);
    _refresh();
  }

  @override
  void dispose() {
    _stopGuard();
    HardwareKeyboard.instance.removeHandler(_onKey);
    // Another editor may already show its own message.
    if (identical(widget.preview.message, _shown)) widget.preview.hide();
    for (final place in _places.values) {
      place.dispose();
    }
    _scroll.dispose();
    _raw.dispose();
    super.dispose();
  }

  bool get _hasChanges =>
      !_isDone &&
      (_rawIsEdited || _unused.isNotEmpty || jsonText(_doc) != _savedText);

  bool get _rawIsEdited => _raw.text != _rawInSync;

  List<dynamic> get _variants =>
      _doc['variants'] is List ? _doc['variants'] as List : const [];

  /// Works wherever the focus is, so the browser never saves its own page.
  bool _onKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey != LogicalKeyboardKey.keyS ||
        !(keyboard.isControlPressed || keyboard.isMetaPressed) ||
        keyboard.isAltPressed) {
      return false;
    }
    final isOnTop = ModalRoute.of(context)?.isCurrent ?? true;
    if (event is KeyDownEvent && isOnTop) unawaited(_save());
    return true;
  }

  /// Recomputes everything that follows from the message.
  void _refresh() {
    if (!_rawIsEdited) _raw.text = _rawInSync = jsonText(_doc, pretty: true);
    final id = _doc['id'];
    _issues = [
      if (widget.takenIds.contains(id))
        const Issue(
          IssueLevel.error,
          'id_taken',
          'id',
          'Another message already has this id. Choose a different one.',
        )
      else if (_isDots(id))
        const Issue(IssueLevel.error, 'id_dots', 'id', _dotsProblem)
      else if (widget.publishedIds.contains(id))
        const Issue(
          IssueLevel.warning,
          'id_used_before',
          'id',
          'This id was used before, by a message that is published. Phones '
              'that saw that one count it for this message too, so some people '
              'may never see this one. Choose a new id to start from zero.',
        ),
      ...checkMessage(_doc),
    ];
    final shown = _shown = _copy(_doc);
    widget.preview.show(shown, variant: _variant);
  }

  void _edit(VoidCallback change, {bool restart = false}) => setState(() {
    change();
    if (restart) _epoch++;
    _variant = _variants.isEmpty ? 0 : _variant.clamp(0, _variants.length - 1);
    _refresh();
  });

  void _set(JsonPath path, Object? value) => _edit(() {
    _unused.remove(pathText(path));
    // Another comparison does not take what was typed for this one.
    if (path.last == 'op') {
      _unused.remove(pathText([...path.take(path.length - 1), 'values']));
    }
    value == null ? removeAt(_doc, path) : setAt(_doc, path, value);
  });

  /// Removes the part at [path] with everything that was typed in it.
  void _remove(JsonPath path) => _edit(() {
    _unused.removeWhere((key, _) => _isInside(key, pathText(path)));
    removeAt(_doc, path);
  }, restart: true);

  static const _dotsProblem =
      'An id cannot be "." or "..", because web addresses leave those out. '
      'Choose a different one.';

  static bool _isDots(Object? id) => id == '.' || id == '..';

  Future<bool> _ask(
    String title,
    String text, {
    required String action,
    required String cancel,
  }) {
    // A phone that covers the page would hide the question.
    widget.preview.isOpen = false;
    return confirm(
      context,
      title: title,
      text: text,
      action: action,
      cancel: cancel,
    );
  }

  bool _isAsking = false;

  Future<void> _cancel() async {
    if (_isSaving || _isDone || _isAsking) return;
    if (_hasChanges) {
      _isAsking = true;
      final drop = await _ask(
        'Leave without saving?',
        'Your changes to this message will be lost.',
        action: 'Leave without saving',
        cancel: 'Stay',
      );
      _isAsking = false;
      if (!drop || !mounted) return;
    }
    _finish();
  }

  void _finish() {
    setState(() => _isDone = true);
    // Only after this frame does PopScope let the page go.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onClose());
  }

  Future<void> _save() async {
    if (_isSaving || _isDone || _isAsking) return;
    final id = _doc['id'];
    if (id is! String || id.isEmpty || widget.takenIds.contains(id)) {
      setState(
        () => _saveProblem = 'Not saved. The message needs an id of its own.',
      );
      _goTo('id');
      return;
    }
    if (_isDots(id)) {
      setState(() => _saveProblem = 'Not saved. $_dotsProblem');
      _goTo('id');
      return;
    }
    if (_unused.keys.firstOrNull case final path?) {
      setState(
        () => _saveProblem =
            'Not saved. Correct or empty this field first: '
            '"${fieldLabel(path)}". What is in it now cannot be used.',
      );
      _goTo(path);
      return;
    }
    if (_rawIsEdited) {
      setState(() {
        _saveProblem =
            'Not saved. You changed the JSON under Advanced: apply or undo '
            'that first.';
        _open.add(_advanced);
      });
      _goTo(_advanced);
      return;
    }
    setState(() {
      _isSaving = true;
      _saveProblem = null;
    });
    try {
      await widget.onSave(_copy(_doc));
      if (mounted) _finish();
    } on Object catch (error) {
      if (mounted) setState(() => _saveProblem = 'Not saved. $error');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _applyRaw() async {
    final Object? value;
    try {
      value = jsonDecode(_raw.text) as Object?;
    } on FormatException catch (error) {
      setState(() => _rawProblem = _describe(error));
      return;
    }
    if (value is! Map<String, dynamic>) {
      setState(() => _rawProblem = 'A message starts with { and ends with }.');
      return;
    }
    if (findLoss(_raw.text) case final problem?) {
      setState(() => _rawProblem = '$problem Nothing was changed.');
      return;
    }
    final formChanged =
        _unused.isNotEmpty || jsonText(_doc, pretty: true) != _rawInSync;
    if (formChanged) {
      final sure = await _ask(
        'Replace your changes in the form?',
        'You changed fields of the form after you started to change the JSON. '
            'The JSON does not have those changes, so they will be lost.',
        action: 'Replace them',
        cancel: 'Keep my changes',
      );
      if (!sure || !mounted) return;
    }
    _rawInSync = _raw.text;
    _rawProblem = null;
    _unused.clear();
    final message = _copy(value);
    _edit(() => _doc = message, restart: true);
  }

  String _describe(FormatException error) {
    final offset = error.offset;
    final line = offset == null || offset > _raw.text.length
        ? ''
        : ' near line ${_raw.text.substring(0, offset).split('\n').length}';
    return 'This is not valid JSON$line: ${error.message}. Nothing was '
        'changed.';
  }

  void _undoRaw() => setState(() {
    _raw.text = _rawInSync = jsonText(_doc, pretty: true);
    _rawProblem = null;
  });

  // ---- Finding a field --------------------------------------------------

  /// Opens the parts that hide the field at [path], then goes there.
  void _goTo(String path) {
    final parts = parsePath(path);
    setState(() {
      if (parts case ['variants', final int index, ...]
          when index < _variants.length) {
        _variant = index;
        _refresh();
      }
      for (final MapEntry(key: name, value: fields) in _look.entries) {
        for (final field in fields) {
          if (_isInside(path, '${_contentPath()}.$field')) _open.add(name);
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final place = _places.entries
          .where(
            (e) =>
                (e.value.context?.mounted ?? false) && _isInside(path, e.key),
          )
          .fold<MapEntry<String, FocusNode>?>(
            null,
            (best, e) =>
                best == null || e.key.length > best.key.length ? e : best,
          )
          ?.value;
      if (place == null) return;
      // One after the other: a focused field scrolls to its cursor, which would
      // stop this.
      await Scrollable.ensureVisible(
        place.context!,
        alignment: 0.1,
        duration: const Duration(milliseconds: 200),
      );
      if (mounted) place.traversalDescendants.firstOrNull?.requestFocus();
    });
  }

  String _contentPath() => 'variants[$_variant].content';

  static bool _isInside(String path, String outer) =>
      path == outer || path.startsWith('$outer.') || path.startsWith('$outer[');

  // ---- Building ---------------------------------------------------------

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !_hasChanges && !_isSaving,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_cancel());
    },
    // Tab goes from the form to its buttons, not to the bar at the top.
    child: FocusTraversalGroup(
      child: Material(
        child: Column(
          children: [
            Expanded(
              // What is typed while saving would not be part of the save.
              child: AbsorbPointer(
                absorbing: _isSaving,
                child: ExcludeFocus(excluding: _isSaving, child: _form()),
              ),
            ),
            _actions(),
          ],
        ),
      ),
    ),
  );

  Widget _actions() {
    final theme = Theme.of(context);
    return Material(
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (_saveProblem case final problem?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 120),
                child: SingleChildScrollView(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      problem,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: _isSaving ? null : _cancel,
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: _isSaving ? null : _save,
                  child: Text(_isSaving ? 'Saving…' : 'Save draft'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _form() => SingleChildScrollView(
    controller: _scroll,
    padding: const EdgeInsets.all(16),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: FocusTraversalGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (_issues.isNotEmpty) _summary(),
              _section('Basics', [
                _field(['id']),
                _switch('enabled'),
                _field(['layout']),
                _switch('showCloseButton'),
              ]),
              _section('When it shows', _when()),
              _section('Who sees it', [
                const Text(
                  'An empty field means everyone. When several are filled in, '
                  'all of them must fit.',
                ),
                ..._object(['targeting']),
                _rules(),
              ]),
              _section('How often', _object(['frequency'])),
              _section('Content', _content()),
              _section(null, [
                _fold(_advanced, const [], _rawJson),
              ]),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _section(String? title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [if (title != null) _heading(title), ...children],
      ),
    ),
  );

  Widget _heading(String text, {bool small = false}) {
    final styles = Theme.of(context).textTheme;
    return Semantics(
      header: true,
      child: Text(text, style: small ? styles.titleSmall : styles.titleLarge),
    );
  }

  Widget _summary() {
    final errors = _issues.where((i) => i.level == IssueLevel.error).length;
    final warnings = _issues.length - errors;
    String count(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
    return _section(null, [
      Semantics(
        liveRegion: true,
        child: Text(
          errors > 0
              ? 'Apps would skip this message: ${count(errors, 'problem')}. '
                    'You can save it as a draft, but not publish it.'
              : '${count(warnings, 'warning')}. The message can be published.',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final issue in _issues)
            InkWell(
              onTap: () => _goTo(issue.path),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: _issueText(issue, name: fieldLabel(issue.path)),
              ),
            ),
        ],
      ),
    ]);
  }

  Widget _issueText(Issue issue, {String name = ''}) {
    final colors = Theme.of(context).colorScheme;
    final isError = issue.level == IssueLevel.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Icon(
          isError ? Icons.error_outline : Icons.warning_amber,
          size: 20,
          color: isError ? colors.error : colors.tertiary,
          semanticLabel: isError ? 'Problem' : 'Warning',
        ),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                if (name.isNotEmpty)
                  TextSpan(
                    text: '$name. ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                TextSpan(text: issue.message),
              ],
            ),
            style: TextStyle(color: isError ? colors.error : null),
          ),
        ),
      ],
    );
  }

  /// Wraps the field or group at [path] so that [_goTo] finds it, and puts its
  /// problems below it.
  Widget _place(JsonPath path, List<Widget> children, {bool isGroup = false}) {
    final text = pathText(path);
    final value = getAt(_doc, path);
    final type = fieldAt(path)?.$1;
    return Focus(
      key: ValueKey(text),
      focusNode: _places.putIfAbsent(text, FocusNode.new),
      canRequestFocus: false,
      skipTraversal: true,
      // Without this, loose texts around a field become part of it, and then
      // the whole group is its click area on the web.
      child: Semantics(
        container: !isGroup,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: isGroup ? 12 : 4,
          children: [
            ...children,
            if (type != null && !_fits(type, value))
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'The message has ${jsonText(value)} here, which does not '
                    'work. A new value replaces it.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  TextButton(
                    onPressed: () => _remove(path),
                    child: const Text('Remove it'),
                  ),
                ],
              ),
            for (final issue in _issues)
              if (issue.path == text || !isGroup && _isInside(issue.path, text))
                _issueText(issue),
          ],
        ),
      ),
    );
  }

  static bool _fits(FieldType type, Object? value) =>
      value == null ||
      switch (type) {
        TextType() || ColorType() || DateType() => value is String,
        BoolType() => value is bool,
        NumberType() || WholeNumberType() => value is num && value.isFinite,
        ChoiceType(:final values) => values.contains(value),
        TextListType() || ObjectListType() => value is List,
        FreeObjectType() || ObjectType() => value is Map,
      };

  /// A whole object without a title: all its fields.
  List<Widget> _object(JsonPath path) {
    final (type, _) = fieldAt(path)!;
    return [
      _place(path, [
        _wrap([
          for (final MapEntry(key: name, value: field)
              in (type as ObjectType).fields.entries)
            if (field is! ObjectListType) _field([...path, name]),
        ]),
      ], isGroup: true),
    ];
  }

  // ---- Rules people make themselves -------------------------------------

  static const _rulesPath = ['targeting', 'rules'];

  Widget _rules() {
    final (_, words) = fieldAt(_rulesPath)!;
    final stored = getAt(_doc, _rulesPath);
    final count = stored is List ? stored.length : 0;
    return _place(_rulesPath, [
      _heading(words.label, small: true),
      _quietText(words.help!),
      for (var i = 0; i < count; i++) _rule(i, count),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _edit(() {
            if (stored is! List) setAt(_doc, _rulesPath, <dynamic>[]);
            (getAt(_doc, _rulesPath)! as List).add(<String, dynamic>{
              'attribute': '',
              'op': 'any_of',
            });
          }),
          icon: const Icon(Icons.add),
          label: const Text('Add a rule'),
        ),
      ),
    ], isGroup: true);
  }

  Widget _rule(int index, int count) {
    final path = [..._rulesPath, index];
    final values = [...path, 'values'];
    final op = getAt(_doc, [...path, 'op']);
    final stored = getAt(_doc, values);
    final needsNone = op == 'is_set' || op == 'is_not_set';
    final number = switch (stored) {
      [final String text] => parseNumber(text),
      _ => null,
    };
    // What an earlier comparison left behind, such as "gold, silver".
    final leftover = stored is List && stored.isNotEmpty && number == null
        ? stored.join(', ')
        : null;
    return _place(path, [
      _wrap([
        _field([...path, 'attribute']),
        _field([...path, 'op']),
        if (op == 'at_least' || op == 'at_most')
          _Narrow(
            child: _place(values, [
              NumberInput(
                key: ValueKey('$_epoch ${pathText(values)} number'),
                label: 'Number',
                value: number,
                onChanged: (number) => _set(
                  values,
                  number == null ? null : [numberText(number)],
                ),
                unused: _unused[pathText(values)] as String? ?? leftover,
                onUnused: (input) =>
                    setState(() => _unused[pathText(values)] = input),
              ),
            ]),
          )
        else if (!needsNone || stored != null)
          _field(values),
      ]),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () {
            _remove(count == 1 ? _rulesPath : path);
            _moveUnused(_rulesPath, index + 1, -1);
          },
          icon: const Icon(Icons.delete_outline),
          label: Text('Remove rule ${index + 1}'),
        ),
      ),
    ], isGroup: true);
  }

  /// Puts narrow fields next to each other where there is room.
  Widget _wrap(List<Widget> fields) => LayoutBuilder(
    builder: (context, constraints) => Wrap(
      spacing: 12,
      runSpacing: 16,
      children: [
        for (final field in fields)
          SizedBox(
            width: field is _Narrow && constraints.maxWidth > 240
                ? 240
                : constraints.maxWidth,
            child: field,
          ),
      ],
    ),
  );

  /// The right input for one field, or a group of them for an object.
  /// [note] says why it has no effect.
  Widget _field(JsonPath path, {String? note, bool quiet = false}) {
    final (type, words) = fieldAt(path)!;
    final stored = getAt(_doc, path);
    final value = _fits(type, stored) ? stored : null;
    final why = quiet ? null : note ?? _whyNoEffect(path);

    if (type is ObjectType) {
      return _place(path, [
        _heading(words.label, small: true),
        if (why != null) _quietText(why),
        if (words.help != null) _quietText(words.help!),
        _wrap([
          for (final name in type.fields.keys)
            _field([...path, name], quiet: quiet || why != null),
        ]),
      ], isGroup: true);
    }

    final key = ValueKey('$_epoch ${pathText(path)}');
    final unused = _unused[pathText(path)];
    void changed(Object? value) => _set(path, value);
    void hold(Object input) => setState(() => _unused[pathText(path)] = input);
    final input = switch (type) {
      ChoiceType(:final values) => ChoiceInput(
        key: key,
        label: words.label,
        hint: words.hint,
        value: stored,
        choices: {for (final value in values) value: words.choice(value)},
        onChanged: changed,
      ),
      BoolType() => ChoiceInput(
        key: key,
        label: words.label,
        hint: words.hint,
        value: stored,
        choices: const {true: 'Yes', false: 'No'},
        onChanged: changed,
      ),
      NumberType() || WholeNumberType() => NumberInput(
        key: key,
        label: words.label,
        hint: words.hint,
        value: value as num?,
        whole: type is WholeNumberType,
        onChanged: changed,
        unused: unused as String?,
        onUnused: hold,
      ),
      ColorType() => ColorInput(
        key: key,
        label: words.label,
        hint: words.hint,
        value: value as String?,
        onChanged: changed,
      ),
      DateType() => DateInput(
        label: words.label,
        hint: words.hint,
        value: value as String?,
        isEnd: path.last == 'endAt',
        onChanged: changed,
      ),
      TextListType() => ListInput(
        key: key,
        label: words.label,
        hint: words.hint,
        suggestions: words.suggestions,
        value: value as List? ?? const [],
        onChanged: changed,
      ),
      FreeObjectType() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          _heading(words.label, small: true),
          ParamsInput(
            key: key,
            value: value as Map? ?? const {},
            onChanged: changed,
            unused: unused,
            onUnused: hold,
          ),
        ],
      ),
      _ => PlainTextInput(
        key: key,
        label: words.label,
        hint: words.hint,
        lines: words.lines,
        value: value as String?,
        onChanged: changed,
      ),
    };
    final field = _place(path, [
      input,
      if (words.help != null) _quietText(words.help!),
      if (why != null) _quietText(why),
    ]);
    final isNarrow = switch (type) {
      DateType() || TextListType() || FreeObjectType() => false,
      ChoiceType() || TextType() => words.short || path.contains('style'),
      _ => true,
    };
    return isNarrow ? _Narrow(child: field) : field;
  }

  Widget _quietText(String text) => Text(
    text,
    style: Theme.of(context).textTheme.bodySmall,
  );

  Widget _switch(String name) {
    final stored = _doc[name];
    return _place(
      [name],
      [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(fieldAt([name])!.$2.label),
          value: stored != false,
          onChanged: (value) => _set([name], value),
        ),
      ],
    );
  }

  List<Widget> _when() {
    final trigger = _doc['trigger'];
    final type = getAt(trigger, ['type']) ?? 'on_launch';
    Widget? only(String name, String wanted) {
      if (type == wanted) return _field(['trigger', name]);
      final isEmpty =
          getAt(trigger, [name]) == null &&
          !_unused.containsKey('trigger.$name');
      if (isEmpty) return null;
      return _field(
        ['trigger', name],
        note: 'Not used: the message does not wait for this.',
      );
    }

    return [
      _place(
        ['trigger'],
        [
          _field(['trigger', 'type']),
          ?only('routePath', 'on_route'),
          ?only('eventName', 'on_event'),
          ?only('eventParamsMatch', 'on_event'),
          _wrap([
            _field(['trigger', 'delayMs']),
          ]),
        ],
        isGroup: true,
      ),
      _field(['startAt']),
      _field(['endAt']),
    ];
  }

  // ---- Variants ---------------------------------------------------------

  int _weight(Object? variant) => switch (getAt(variant, ['weight'])) {
    final num weight when weight.isFinite && weight >= 1 => weight.toInt(),
    null => 1,
    _ => 0,
  };

  String _share(Object? variant) {
    final all = _variants.fold(0, (sum, v) => sum + _weight(v));
    return all == 0 ? '0%' : '${(_weight(variant) * 100 / all).round()}%';
  }

  void _addVariant(Object variant, {required int at}) => _edit(() {
    if (_doc['variants'] is! List) setAt(_doc, ['variants'], <dynamic>[]);
    _variants.insert(at, variant);
    _moveUnused(['variants'], at, 1);
    _variant = at;
  }, restart: true);

  /// What was typed stays with its item when the items of [list] from [first]
  /// on move [by] places.
  void _moveUnused(JsonPath list, int first, int by) {
    String move(String path) {
      if (!_isInside(path, pathText(list))) return path;
      return switch (parsePath(path).sublist(list.length)) {
        [final int i, ...final rest] when i >= first => pathText([
          ...list,
          i + by,
          ...rest,
        ]),
        _ => path,
      };
    }

    final moved = {
      for (final MapEntry(key: path, value: input) in _unused.entries)
        move(path): input,
    };
    _unused
      ..clear()
      ..addAll(moved);
  }

  Future<void> _deleteVariant() async {
    final sure = await _ask(
      'Delete variant ${_variant + 1}?',
      'Its content is removed from this message.',
      action: 'Delete',
      cancel: 'Keep it',
    );
    if (!sure || !mounted) return;
    final index = _variant;
    _remove(['variants', index]);
    _moveUnused(['variants'], index + 1, -1);
  }

  List<Widget> _content() {
    final variants = _variants;
    final weight = getAt(variants, [_variant, 'weight']);
    return [
      _place(
        ['variants'],
        [
          const Text(
            'Make more than one variant to show different content to different '
            'people. Everyone keeps seeing the same one.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, Object? variant) in variants.indexed)
                ChoiceChip(
                  label: Text('Variant ${i + 1} · ${_share(variant)}'),
                  selected: i == _variant,
                  onSelected: (_) => _edit(() => _variant = i),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton.icon(
                onPressed: () => _addVariant(<String, dynamic>{
                  if (weight is num) 'weight': weight,
                  'content': <String, dynamic>{},
                }, at: variants.length),
                icon: const Icon(Icons.add),
                label: const Text('Add variant'),
              ),
              if (variants.isNotEmpty) ...[
                TextButton.icon(
                  onPressed: () => _addVariant(
                    cloneJson(getAt(variants, [_variant])) ??
                        <String, dynamic>{},
                    at: _variant + 1,
                  ),
                  icon: const Icon(Icons.copy),
                  label: const Text('Duplicate'),
                ),
                TextButton.icon(
                  onPressed: _deleteVariant,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete variant'),
                ),
              ],
            ],
          ),
        ],
        isGroup: true,
      ),
      if (variants.isNotEmpty) _variantForm(),
    ];
  }

  Widget _variantForm() {
    final variant = ['variants', _variant];
    final content = [...variant, 'content'];
    return _place(variant, [
      _wrap([
        _field([...variant, 'weight']),
      ]),
      _quietText(
        'Shown to about ${_share(_variants[_variant])} of people. A variant '
        'with twice the weight is shown twice as often.',
      ),
      _place(content, [
        _field([...content, 'title']),
        _field([...content, 'body']),
        _field([...content, 'imageUrl']),
        _button([...content, 'primaryCta']),
        _button([...content, 'secondaryCta']),
        _wrap([
          _field([...content, 'backgroundColor']),
          _field([...content, 'textColor']),
        ]),
        _heading('Look'),
        _quietText(
          'Everything here is optional. Empty fields use the default shown in '
          'the field.',
        ),
        _place(
          [...content, 'style'],
          [
            for (final MapEntry(key: name, value: fields) in _look.entries)
              _lookPart(name, [
                for (final field in fields) [...content, ...parsePath(field)],
              ]),
          ],
          isGroup: true,
        ),
      ], isGroup: true),
    ], isGroup: true);
  }

  Widget _button(JsonPath path) {
    final (_, words) = fieldAt(path)!;
    final name = words.label.toLowerCase();
    if (getAt(_doc, path) == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _edit(
            () => setAt(_doc, path, <String, dynamic>{
              'label': '',
              'action': 'close',
            }),
            restart: true,
          ),
          icon: const Icon(Icons.add),
          label: Text('Add the $name'),
        ),
      );
    }
    final action = getAt(_doc, [...path, 'action']) ?? 'close';
    final url = getAt(_doc, [...path, 'url']);
    final why = _whyNoEffect(path);
    return _place(path, [
      _heading(words.label, small: true),
      if (why != null) _quietText(why),
      _field([...path, 'label']),
      _field([...path, 'action']),
      if (action != 'close' || url != null)
        _field(
          [...path, 'url'],
          note: action == 'close'
              ? 'Not used: this button only closes the message.'
              : null,
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _remove(path),
          icon: const Icon(Icons.delete_outline),
          label: Text('Remove the $name'),
        ),
      ),
    ], isGroup: true);
  }

  String? _whyNoEffect(JsonPath path) {
    if (path case [
      'variants',
      final int index,
      'content',
      final Object _,
      ...,
    ]) {
      return whyNoEffect(
        pathText(path.sublist(3)),
        _doc,
        getAt(_doc, ['variants', index, 'content']),
      );
    }
    return null;
  }

  Widget _lookPart(String name, List<JsonPath> fields) => _fold(
    name,
    fields,
    () {
      final button = fields.first.sublist(0, fields.first.length - 1);
      if (const ['primaryCta', 'secondaryCta'].contains(button.last) &&
          getAt(_doc, button) is! Map) {
        return [const Text('Add this button first, see above.')];
      }
      final reasons = {for (final field in fields) _whyNoEffect(field)};
      final shared = reasons.length == 1 ? reasons.single : null;
      return [
        if (shared != null) _quietText(shared),
        _wrap([
          for (final field in fields) _field(field, quiet: shared != null),
        ]),
      ];
    },
  );

  /// A part that is closed at first. Its title counts the problems inside.
  Widget _fold(
    String name,
    List<JsonPath> fields,
    List<Widget> Function() children,
  ) {
    final isOpen = _open.contains(name);
    final paths = fields.map(pathText);
    final count = _issues
        .where((issue) => paths.any((p) => _isInside(issue.path, p)))
        .length;
    final used = fields.any((path) => getAt(_doc, path) != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: isOpen,
          child: ListTile(
            key: ValueKey('part $name'),
            contentPadding: EdgeInsets.zero,
            title: Text(name),
            subtitle: count > 0
                ? Text('$count to look at')
                : used
                ? const Text('Changed')
                : null,
            trailing: Icon(isOpen ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(
              () => isOpen ? _open.remove(name) : _open.add(name),
            ),
          ),
        ),
        if (isOpen)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: children(),
            ),
          ),
      ],
    );
  }

  List<Widget> _rawJson() => [
    const Text(
      'Everything in this message, also fields this form does not know. '
      'Changes here count after you apply them.',
    ),
    _place(
      [
        _advanced,
      ],
      [
        TextField(
          key: const ValueKey('raw json'),
          controller: _raw,
          minLines: 8,
          maxLines: 24,
          autocorrect: false,
          enableSuggestions: false,
          decoration: fieldDecoration('Message as JSON'),
          onChanged: (_) => setState(() => _rawProblem = null),
        ),
      ],
    ),
    if (_rawProblem case final problem?)
      Semantics(
        liveRegion: true,
        child: Text(
          problem,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.tonal(
          onPressed: _rawIsEdited ? _applyRaw : null,
          child: const Text('Apply JSON'),
        ),
        TextButton(
          onPressed: _rawIsEdited ? _undoRaw : null,
          child: const Text('Undo JSON changes'),
        ),
      ],
    ),
  ];
}

/// Marks a field that shares its row with others.
class _Narrow extends StatelessWidget {
  const _Narrow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
