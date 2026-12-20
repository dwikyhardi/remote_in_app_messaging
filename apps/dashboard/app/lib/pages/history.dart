import 'dart:convert';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../changes.dart';
import '../format.dart';
import '../messages.dart';
import '../shell.dart';
import '../widgets.dart';
import 'publish.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({required this.data, super.key});

  final EnvData data;

  @override
  Widget build(BuildContext context) => LoadView(
    load: data.api.versions,
    builder: (context, versions, reload) => PageBody(
      title: 'History',
      children: [
        if (versions.isEmpty)
          NoticeBox(
            'Nothing is published yet. Every version you publish is kept here, '
            'and you can make an old one live again.',
            action: TextButton(
              onPressed: () => data.go('publish'),
              child: const Text('Go to publish'),
            ),
          ),
        for (final version in versions)
          Section(
            title: _titleOf(version),
            children: [
              Text(_about(version)),
              if (version.note.isNotEmpty) Text('Note: ${version.note}'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => data.go('history', '${version.number}'),
                    child: Text('View version ${version.number}'),
                  ),
                  if (!version.current)
                    _MakeLiveButton(
                      data: data,
                      number: version.number,
                      onDone: reload,
                    ),
                ],
              ),
            ],
          ),
      ],
    ),
  );
}

String _titleOf(Version version) =>
    'Version ${version.number}${version.current ? ' (live now)' : ''}';

String _about(Version version) =>
    '${formatTime(version.createdAt)} by ${version.createdBy}, '
    '${count(version.messageCount, 'message')}.'
    '${version.isRollback ? ' Same content as version '
              '${version.sourceNumber}.' : ''}';

/// One version, next to the one that is live now.
class VersionPage extends StatelessWidget {
  const VersionPage({required this.data, required this.number, super.key});

  final EnvData data;
  final int number;

  @override
  Widget build(BuildContext context) => LoadView(
    load: () => data.api.version(number),
    builder: (context, version, reload) {
      final live = data.draft.published;
      final isSame = jsonEquals(live?.document, version.document);
      return PageBody(
        title: _titleOf(version),
        actions: [
          OutlinedButton(
            onPressed: () => data.go('history'),
            child: const Text('All versions'),
          ),
        ],
        children: [
          Text(_about(version)),
          if (version.note.isNotEmpty) Text('Note: ${version.note}'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!version.current)
                _MakeLiveButton(data: data, number: number, onDone: reload),
              _CopyButton(data: data, number: number),
            ],
          ),
          if (!version.current && live != null) ...[
            Text(
              isSame
                  ? 'It has the same content as version ${live.number}, which '
                        'is live now.'
                  : 'Making it live again would change this compared to '
                        'version ${live.number}, which is live now:',
            ),
            if (!isSame)
              ChangesView(before: live.document, after: version.document),
          ],
          for (final message in messagesOf(version.document))
            Card(
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                title: Text('${message['id']}'),
                subtitle: titleOf(message).isEmpty
                    ? null
                    : Text(titleOf(message)),
                childrenPadding: const EdgeInsets.all(12),
                children: [
                  SelectableText(
                    const JsonEncoder.withIndent('  ').convert(message),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.data, required this.number});

  final EnvData data;
  final int number;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _busy = false;

  Future<void> _copy() async {
    if (_busy) return;
    _busy = true;
    final _CopyButton(:data, :number) = widget;
    if (await mayReplaceDrafts(
          context,
          data.draft,
          'Copying version $number',
        ) &&
        mounted) {
      final worked = await attempt(
        context,
        () => data.api.copyToDraft(number, data.draft.draftRev),
        done: 'The drafts now hold version $number. Apps do not change yet.',
      );
      // Stays busy, because a second tap can come before the page is gone.
      if (worked) return data.go('messages');
      await data.refresh();
    }
    _busy = false;
  }

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: _copy,
    child: const Text('Copy into drafts'),
  );
}

class _MakeLiveButton extends StatelessWidget {
  const _MakeLiveButton({
    required this.data,
    required this.number,
    required this.onDone,
  });

  final EnvData data;
  final int number;
  final Future<void> Function() onDone;

  @override
  Widget build(BuildContext context) => FilledButton.tonal(
    onPressed: () async {
      final live = data.draft.published?.number;
      if (live == null) return;
      final agreed = await confirm(
        context,
        title: 'Make version $number live again?',
        text:
            'Apps in ${data.env.name} then get the content of version $number '
            'instead of version $live. It is added to the history as a new '
            'version. Your drafts do not change.',
        action: 'Make it live',
      );
      if (!agreed || !context.mounted) return;
      Version? version;
      await attempt(context, () async {
        version = await data.api.rollback(number, live);
      });
      // Opened first, because the button goes away when the page refreshes.
      final shown = version != null && context.mounted
          ? showNowLive(context, data, version!)
          : null;
      await data.refresh();
      await onDone();
      await shown;
    },
    child: const Text('Make this version live again'),
  );
}
