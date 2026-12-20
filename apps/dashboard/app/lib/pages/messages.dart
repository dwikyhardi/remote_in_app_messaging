import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../messages.dart';
import '../shell.dart';
import '../widgets.dart';

/// The drafts in the order apps try them, with what is live right now.
class MessagesPage extends StatefulWidget {
  const MessagesPage({required this.data, super.key});

  final EnvData data;

  @override
  State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  late final MessageFilter _filter = _data.dashboard.filters.putIfAbsent(
    '${_data.app.slug}/${_data.env.slug}',
    MessageFilter.new,
  );
  late final _search = TextEditingController(text: _filter.text);
  bool _busy = false;

  EnvData get _data => widget.data;

  Draft get _draft => _data.draft;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Runs one change at a time. Buttons stay enabled, so that the keyboard
  /// focus does not get lost.
  Future<void> _change(Future<void> Function() action, {String? done}) async {
    if (_busy) return;
    _busy = true;
    final worked = await attempt(context, action, done: done);
    // After a failure the list may be out of date, for example when somebody
    // else changed it.
    if (!worked && mounted) await _data.refresh();
    _busy = false;
  }

  Future<void> _move(int from, int to) => _change(() async {
    final ids = [for (final message in _draft.messages) message.id];
    ids.insert(to, ids.removeAt(from));
    _data.use(await _data.api.reorder(_draft.draftRev, ids));
  });

  Future<void> _turn(DraftMessage message, {required bool on}) => _change(
    () async {
      await _data.api.saveMessage(message.id, message.rev, {
        ...message.json,
        'enabled': on,
      });
      await _data.refresh();
    },
    done: '${message.id} is ${on ? 'on' : 'off'} in the drafts.',
  );

  Future<void> _duplicate(DraftMessage message) {
    final id = freeId('${message.id}-copy', takenIds(_draft));
    return _change(
      () async {
        await _data.api.addMessage({...message.json, 'id': id});
        await _data.refresh();
      },
      done: 'Added $id at the end of the list.',
    );
  }

  Future<void> _delete(DraftMessage message, {required bool published}) async {
    final agreed = await confirm(
      context,
      title: 'Delete ${message.id}?',
      text: published
          ? 'This removes it from the drafts. App users keep getting it until '
                'you publish.'
          : 'It is not published now. You can get it back only if an older '
                'version in the history has it.',
      action: 'Delete',
    );
    if (!agreed || !mounted) return;
    await _change(() async {
      await _data.api.deleteMessage(message.id, message.rev);
      await _data.refresh();
    }, done: '${message.id} is deleted from the drafts.');
  }

  void _clearFilter() => setState(() {
    _search.clear();
    _filter
      ..text = ''
      ..status = null
      ..layout = null
      ..trigger = null;
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final published = messagesById(_draft.published?.document);
    final drafts = _draft.messages;
    final draftIds = {for (final message in drafts) message.id};
    final deleted = published.entries.where((e) => !draftIds.contains(e.key));

    final rows = [
      for (final (i, message) in drafts.indexed)
        if (messageStatus(published[message.id], now) case final status
            when _filter.fits(message.json, status))
          _MessageRow(
            key: ValueKey(message.id),
            message: message.json,
            published: published[message.id],
            status: status,
            issues: message.issues,
            onEdit: () => _data.go('messages', message.id),
            onMoveUp: _filter.isEmpty && i > 0 ? () => _move(i, i - 1) : null,
            onMoveDown: _filter.isEmpty && i < drafts.length - 1
                ? () => _move(i, i + 1)
                : null,
            onTurn: () => _turn(message, on: !isOn(message.json)),
            onDuplicate: () => _duplicate(message),
            onDelete: () =>
                _delete(message, published: published.containsKey(message.id)),
          ),
      for (final MapEntry(key: id, value: message) in deleted)
        if (messageStatus(message, now) case final status
            when _filter.fits(message, status))
          _MessageRow(
            key: ValueKey(('deleted', id)),
            message: message,
            published: message,
            status: status,
            isDeleted: true,
          ),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final child in [
          PageHeader(
            title: 'Messages',
            actions: [
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('New message'),
                onPressed: () => _data.go('new'),
              ),
            ],
          ),
          PublishNotice(data: _data),
          if (drafts.isNotEmpty || deleted.isNotEmpty) ...[
            _filters(),
            Text(
              _filter.isEmpty
                  ? 'Order matters: when more than one message fits, the app '
                        'shows the first one in this list.'
                  : 'Showing ${rows.length} of '
                        '${drafts.length + deleted.length}. '
                        'Clear the search and filters to change the order.',
            ),
          ],
          ...rows,
          if (rows.isEmpty && !_filter.isEmpty)
            NoticeBox(
              'No message fits this search.',
              action: TextButton(
                onPressed: _clearFilter,
                child: const Text('Show all messages'),
              ),
            ),
        ])
          Center(
            key: child.key,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: SizedBox(width: double.infinity, child: child),
              ),
            ),
          ),
      ],
    );
  }

  Widget _filters() => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 12.0;
      final all = constraints.maxWidth;
      final isWide = all >= 280 + 3 * (200 + gap);
      final half = (all - gap) / 2;
      // Large text needs the whole width.
      final fits = half >= MediaQuery.textScalerOf(context).scale(140);
      final width = isWide
          ? 200.0
          : fits
          ? half
          : all;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: isWide ? 280 : width,
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                labelText: isWide ? 'Search id, title and text' : 'Search',
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (text) => setState(() => _filter.text = text),
            ),
          ),
          _choice(width, 'Status', _filter.status, statusNames, (value) {
            _filter.status = value;
          }),
          _choice(width, 'Layout', _filter.layout, layoutNames, (value) {
            _filter.layout = value;
          }),
          _choice(width, 'Shows when', _filter.trigger, triggerNames, (value) {
            _filter.trigger = value;
          }),
          if (!_filter.isEmpty)
            TextButton(
              onPressed: _clearFilter,
              child: const Text('Clear search and filters'),
            ),
        ],
      );
    },
  );

  Widget _choice<T>(
    double width,
    String label,
    T? value,
    Map<T, String> names,
    ValueChanged<T?> onChoose,
  ) => SizedBox(
    width: width,
    child: DropdownButtonFormField<T?>(
      // A new key, because the field reads its value only once.
      key: ValueKey((label, value)),
      initialValue: value,
      isExpanded: true,
      // Long choices get a second line in the menu, but not in the field.
      selectedItemBuilder: (_) => [
        for (final name in ['All', ...names.values])
          Text(name, overflow: TextOverflow.ellipsis),
      ],
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(child: Text('All')),
        for (final MapEntry(:key, value: name) in names.entries)
          DropdownMenuItem(value: key, child: Text(name)),
      ],
      onChanged: (value) => setState(() => onChoose(value)),
    ),
  );
}

/// Says what app users get now and what is still waiting to be published.
class PublishNotice extends StatelessWidget {
  const PublishNotice({required this.data, super.key});

  final EnvData data;

  @override
  Widget build(BuildContext context) {
    final changes = unpublishedCount(data.draft);
    final published = data.draft.published;
    if (published == null && changes == 0) {
      return const NoticeBox(
        'There are no messages yet. Add one; app users see it only after '
        'you publish.',
      );
    }
    final now = published == null
        ? 'Nothing is published yet, so app users see no messages.'
        : 'App users get version ${published.number}, published '
              '${formatTime(published.publishedAt)}.';
    return NoticeBox(
      changes == 0
          ? 'Everything here is published. $now'
          : '${count(changes, 'change')} in the drafts '
                '${changes == 1 ? 'is' : 'are'} not published yet. $now',
      action: changes == 0
          ? null
          : FilledButton(
              onPressed: () => data.go('publish'),
              child: const Text('Review and publish'),
            ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    required this.message,
    required this.published,
    required this.status,
    this.issues = const [],
    this.isDeleted = false,
    this.onEdit,
    this.onMoveUp,
    this.onMoveDown,
    this.onTurn,
    this.onDuplicate,
    this.onDelete,
    super.key,
  });

  final Json message;
  final Json? published;
  final MessageStatus status;
  final List<Issue> issues;
  final bool isDeleted;
  final VoidCallback? onEdit;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onTurn;
  final VoidCallback? onDuplicate;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final id = message['id'] as String;
    final title = titleOf(message);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(title.isEmpty ? id : title, style: text.titleMedium),
        if (title.isNotEmpty) Text(id, style: text.bodySmall),
        Text(_summary(), style: text.bodySmall),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 8, children: _marks()),
      ],
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: _RowInkWell(
              onTap: onEdit,
              child: Semantics(
                button: !isDeleted,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: details,
                ),
              ),
            ),
          ),
          if (!isDeleted) ...[
            IconButton(
              icon: const Icon(Icons.arrow_upward),
              tooltip: 'Move $id up',
              onPressed: onMoveUp,
            ),
            IconButton(
              icon: const Icon(Icons.arrow_downward),
              tooltip: 'Move $id down',
              onPressed: onMoveDown,
            ),
            PopupMenuButton<VoidCallback?>(
              tooltip: 'More for $id',
              onSelected: (choose) => choose?.call(),
              itemBuilder: (_) => [
                PopupMenuItem(value: onEdit, child: const Text('Edit')),
                PopupMenuItem(
                  value: onDuplicate,
                  child: const Text('Duplicate'),
                ),
                PopupMenuItem(
                  value: onTurn,
                  child: Text(isOn(message) ? 'Turn off' : 'Turn on'),
                ),
                PopupMenuItem(value: onDelete, child: const Text('Delete')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _summary() {
    final start = formatMessageDate(message['startAt']);
    final end = formatMessageDate(message['endAt']);
    final layout = layoutOf(message);
    final trigger = triggerOf(message);
    return [
      layoutNames[layout] ?? '$layout',
      triggerNames[trigger] ?? '${trigger ?? 'No trigger'}',
      if (start != null) 'From $start',
      if (end != null) 'Until $end',
    ].join(' · ');
  }

  List<Widget> _marks() {
    final errors = issues.where((i) => i.level == IssueLevel.error).length;
    final warnings = issues.length - errors;
    final changed =
        !isDeleted && published != null && !jsonEquals(published, message);
    final wasOn = status != MessageStatus.draft && isOn(published!);
    return [
      _Mark(_statusIcons[status]!, statusNames[status]!, strong: true),
      if (isDeleted)
        _Mark(
          Icons.delete_outline,
          status == MessageStatus.live
              ? 'Deleted, still live until you publish'
              : 'Deleted, still published until you publish',
        ),
      if (changed) const _Mark(Icons.edit_outlined, 'Unpublished changes'),
      if (!isDeleted && !isOn(message) && (published == null || wasOn))
        const _Mark(Icons.toggle_off_outlined, 'Turned off in the drafts'),
      if (changed && isOn(message) && !wasOn)
        const _Mark(Icons.toggle_on_outlined, 'Turned on in the drafts'),
      if (errors > 0)
        _Mark(
          Icons.error_outline,
          '${count(errors, 'problem')} to fix before publishing',
          isError: true,
        ),
      if (warnings > 0) _Mark(Icons.warning_amber, count(warnings, 'warning')),
    ];
  }
}

/// Takes taps beside the buttons of a [Row] only, but lights up all of it.
class _RowInkWell extends InkResponse {
  const _RowInkWell({super.onTap, super.child})
    : super(containedInkWell: true, highlightShape: BoxShape.rectangle);

  @override
  RectCallback getRectCallback(RenderBox referenceBox) => () {
    var row = referenceBox.parent;
    while (row is! RenderFlex) {
      row = row!.parent;
    }
    return -referenceBox.localToGlobal(Offset.zero, ancestor: row) & row.size;
  };
}

const Map<MessageStatus, IconData> _statusIcons = {
  MessageStatus.draft: Icons.edit_note,
  MessageStatus.scheduled: Icons.schedule,
  MessageStatus.live: Icons.sensors,
  MessageStatus.ended: Icons.event_busy,
  MessageStatus.off: Icons.pause_circle_outline,
};

class _Mark extends StatelessWidget {
  const _Mark(
    this.icon,
    this.label, {
    this.strong = false,
    this.isError = false,
  });

  final IconData icon;
  final String label;
  final bool strong;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (null) {
      _ when isError => (colors.errorContainer, colors.onErrorContainer),
      _ when strong => (colors.primaryContainer, colors.onPrimaryContainer),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(icon, size: 16, color: foreground),
            Flexible(
              child: Text(
                label,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
