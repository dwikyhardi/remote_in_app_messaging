import 'dart:convert';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'editor/words.dart';
import 'format.dart';
import 'messages.dart';
import 'widgets.dart';

/// Shows in words what would change between two files.
class ChangesView extends StatelessWidget {
  ChangesView({required Object? before, required Object? after, super.key})
    : _diff = diffDocuments(before, after),
      _before = messagesById(before),
      _after = messagesById(after);

  final MessagesDiff _diff;
  final Map<String, Json> _before;
  final Map<String, Json> _after;

  /// Whether the messages end up in another order than the old ones followed by
  /// the added ones.
  bool get _hasNewOrder => !jsonEquals(
    [..._after.keys],
    [
      ..._before.keys.where(_after.containsKey),
      ..._after.keys.where((id) => !_before.containsKey(id)),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      if (_diff.added.isNotEmpty)
        Section(
          title: 'Added messages',
          children: [
            for (final id in _diff.added) Text(_name(id, _after[id])),
          ],
        ),
      if (_diff.removed.isNotEmpty)
        Section(
          title: 'Removed messages',
          children: [
            for (final id in _diff.removed) Text(_name(id, _before[id])),
          ],
        ),
      for (final MapEntry(key: id, value: changes) in _diff.changed.entries)
        Section(
          title: 'Changed: ${_name(id, _after[id])}',
          children: [
            for (final change in changes)
              _ChangeText(change, fieldLabel(change.path)),
          ],
        ),
      if (_hasNewOrder)
        Section(
          title: 'New order',
          children: [
            const Text(
              'When more than one message fits, the app shows the first one.',
            ),
            for (final (i, id) in _after.keys.indexed) Text('${i + 1}. $id'),
          ],
        ),
      if (_diff.settings.isNotEmpty)
        Section(
          title: 'Other settings in the file',
          children: [
            for (final change in _diff.settings)
              _ChangeText(change, change.path),
          ],
        ),
    ],
  );

  static String _name(String id, Json? message) {
    final title = message == null ? '' : titleOf(message);
    return title.isEmpty ? id : '$id ("$title")';
  }
}

class _ChangeText extends StatelessWidget {
  const _ChangeText(this.change, this.label);

  final JsonChange change;

  /// Empty when the change is about everything.
  final String label;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.isEmpty ? 'Everything' : label,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        if (!change.added) Text('Before: ${_value(change.before)}'),
        if (change.added)
          Text('Added: ${_value(change.after)}')
        else
          Text(change.removed ? 'Removed' : 'After: ${_value(change.after)}'),
      ],
    ),
  );

  /// Apps treat `1` and `"1"` differently, so texts that could be taken for
  /// something else show both values as JSON.
  String _value(Object? value) {
    final (before, after) = (change.before, change.after);
    final isUnclear =
        _looksLikeOther(before) ||
        _looksLikeOther(after) ||
        before != null &&
            after != null &&
            (before is String) != (after is String);
    return isUnclear ? jsonEncode(value) : _words(value);
  }

  static bool _looksLikeOther(Object? value) {
    if (value is! String || value.isEmpty) return false;
    if (value != value.trim()) return true;
    if (const {'yes', 'no', 'empty', 'empty text'}.contains(value)) return true;
    try {
      jsonDecode(value);
      return true;
    } on FormatException {
      return false;
    }
  }

  static String _words(Object? value) => switch (value) {
    null => 'empty',
    '' => 'empty text',
    final String text => text,
    true => 'yes',
    false => 'no',
    _ => jsonEncode(value),
  };
}

/// Asks before the drafts are replaced, when that loses changes that are not
/// published. [what] replaces them, such as `Copying version 2`.
Future<bool> mayReplaceDrafts(
  BuildContext context,
  Draft draft,
  String what,
) async {
  final changes = unpublishedCount(draft);
  return changes == 0 ||
      await confirm(
        context,
        title: 'Replace the drafts?',
        text:
            '${count(changes, 'change')} in the drafts '
            '${changes == 1 ? 'is' : 'are'} not published. '
            '$what replaces the drafts, and there is no way to get the '
            'changes back.',
        action: 'Replace the drafts',
      );
}
