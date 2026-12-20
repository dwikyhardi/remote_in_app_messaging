import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../changes.dart';
import '../format.dart';
import '../messages.dart';
import '../shell.dart';
import '../widgets.dart';
import 'remote_config.dart';

/// Shows what would change for app users, then publishes exactly that.
class PublishPage extends StatefulWidget {
  const PublishPage({required this.data, super.key});

  final EnvData data;

  @override
  State<PublishPage> createState() => _PublishPageState();
}

class _PublishPageState extends State<PublishPage> {
  final _note = TextEditingController();
  bool _busy = false;
  ApiException? _error;

  EnvData get _data => widget.data;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    // A second tap can come before the button is off.
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    Version? version;
    ApiException? failure;
    try {
      version = await _data.api.publish(
        draftRev: _data.draft.draftRev,
        publishedNumber: _data.draft.published?.number,
        note: _note.text.trim(),
      );
      _note.clear();
    } on ApiException catch (error) {
      failure = error;
    }
    // Also after an error: the next try has to show and send the latest state.
    await _data.refresh();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure;
    });
    if (version != null) await showNowLive(context, _data, version);
  }

  Future<void> _discard() async {
    final agreed = await confirm(
      context,
      title: 'Drop all unpublished changes?',
      text:
          'The drafts become equal to version '
          '${_data.draft.published!.number}. There is no way to get the '
          'changes back.',
      action: 'Drop changes',
    );
    if (!agreed || !mounted) return;
    final worked = await attempt(
      context,
      () async => _data.use(await _data.api.discardDraft(_data.draft.draftRev)),
      done: 'The unpublished changes are gone.',
    );
    if (!worked) await _data.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final draft = _data.draft;
    final changes = unpublishedCount(draft);
    final problems = [
      for (final message in draft.messages)
        for (final issue in message.issues) (message.id, issue),
    ];
    final blocked = problems.any((p) => p.$2.level == IssueLevel.error);
    return PageBody(
      title: 'Publish',
      children: [
        if (_error case final error?)
          NoticeBox(
            error.code != 'stale'
                ? '$error'
                : 'Nothing was published, because somebody changed the drafts '
                      'or published something while you were looking. '
                      '${changes == 0 ? 'There is nothing left to publish '
                                'now.' : 'This page now shows the latest '
                                'changes. Check them, then publish again.'}',
            isError: true,
          ),
        if (changes == 0)
          NoticeBox(
            draft.published == null
                ? 'There is nothing to publish yet. Write a message first.'
                : 'Everything is published. App users get version '
                      '${draft.published!.number}.',
            action: TextButton(
              onPressed: () => _data.go('messages'),
              child: const Text('Go to messages'),
            ),
          )
        else ...[
          Text(
            draft.published == null
                ? 'This is the first version for ${_data.env.name}.'
                : 'This is what changes for app users compared to version '
                      '${draft.published!.number}.',
          ),
          if (problems.isNotEmpty) _Problems(data: _data, problems: problems),
          ChangesView(
            before: draft.published?.document,
            after: draft.document,
          ),
          TextField(
            controller: _note,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              helperText: 'Shown in the history, for you and your team.',
              helperMaxLines: 3,
            ),
          ),
          if (blocked)
            const NoticeBox(
              'Fix the problems above before you publish.',
              isError: true,
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.publish),
                label: Text(
                  _busy
                      ? 'Publishing...'
                      : 'Publish ${count(changes, 'change')} to '
                            '${_data.env.name}',
                ),
                onPressed: blocked || _busy ? null : _publish,
              ),
              if (draft.published != null)
                TextButton(
                  onPressed: _busy ? null : _discard,
                  child: const Text('Drop all unpublished changes'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Problems extends StatelessWidget {
  const _Problems({required this.data, required this.problems});

  final EnvData data;
  final List<(String, Issue)> problems;

  @override
  Widget build(BuildContext context) => Section(
    title: 'Problems',
    children: [
      for (final (id, issue) in problems)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            issue.level == IssueLevel.error
                ? Icons.error_outline
                : Icons.warning_amber,
          ),
          title: Text(
            '${issue.level == IssueLevel.error ? 'Must be fixed' : 'Warning'}'
            ': ${issue.message}',
          ),
          subtitle: Text('Open $id'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => data.go('messages', id),
        ),
    ],
  );
}

/// Tells that [version] is live, where apps read it, and what is left to do.
Future<void> showNowLive(BuildContext context, EnvData data, Version version) =>
    showDialog(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Version ${version.number} is live'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              const Text('Apps get it here the next time they load messages:'),
              CopyBox('${data.readAddress}', label: 'read address'),
              LoadView(
                load: data.api.remoteConfig,
                builder: (_, remote, _) => remote.key == null
                    ? const SizedBox()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          const Text(
                            'Apps that read Firebase Remote Config still get '
                            'the version you sent there last.',
                          ),
                          FilledButton(
                            onPressed: () {
                              // The page below may be gone by now.
                              final navigator = Navigator.of(dialog)..pop();
                              pushToRemoteConfig(
                                navigator.context,
                                data,
                                version.number,
                              );
                            },
                            child: const Text(
                              'Send to Firebase Remote Config',
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Close'),
          ),
        ],
      ),
    );
