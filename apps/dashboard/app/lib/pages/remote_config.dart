import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../changes.dart';
import '../format.dart';
import '../shell.dart';
import '../widgets.dart';

/// Sends published messages to Firebase Remote Config as well.
class RemoteConfigSection extends StatelessWidget {
  const RemoteConfigSection({required this.data, super.key});

  final EnvData data;

  @override
  Widget build(BuildContext context) => LoadView(
    load: data.api.remoteConfig,
    builder: (context, remote, reload) => Section(
      title: 'Firebase Remote Config',
      children: remote.projects.isEmpty
          ? const [
              Text(
                'To send messages through Firebase Remote Config, put a '
                'service account key file (.json) in the "firebase-keys" '
                "folder inside the server's data folder, then load this page "
                'again.',
              ),
            ]
          : remote.key == null
          ? [
              const Text(
                'If your app already reads Remote Config, the dashboard can '
                'put the published messages there.',
              ),
              _Choice(data: data, remote: remote, onSaved: reload),
            ]
          : [
              Text(
                'Messages go to the parameter ${remote.parameter} in the '
                'project ${remote.projects[remote.key] ?? '(key file '
                        '${remote.key} is missing)'}.',
              ),
              Text(_lastPush(remote)),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: data.env.publishedNumber == null
                        ? null
                        : () async {
                            await pushToRemoteConfig(
                              context,
                              data,
                              data.env.publishedNumber!,
                            );
                            await data.refresh();
                            await reload();
                          },
                    child: const Text('Send to Firebase Remote Config'),
                  ),
                  TextButton(
                    onPressed: () => _stop(context, reload),
                    child: const Text('Stop using Remote Config'),
                  ),
                ],
              ),
              _Choice(data: data, remote: remote, onSaved: reload),
            ],
    ),
  );

  String _lastPush(RemoteConfig remote) {
    final published = data.env.publishedNumber;
    if (published == null) return 'Publish a version first, then send it.';
    final last = remote.lastPush;
    if (last == null) return 'Nothing was sent yet.';
    return 'Version ${last.number} was sent ${formatTime(last.at)} by '
        '${last.by}.'
        '${last.number == published ? '' : ' Version $published is live here '
                  'but not sent yet.'}';
  }

  Future<void> _stop(
    BuildContext context,
    Future<void> Function() reload,
  ) async {
    final agreed = await confirm(
      context,
      title: 'Stop using Remote Config?',
      text:
          'The dashboard forgets the key and the parameter name. What is in '
          'Firebase stays there, and apps keep reading it.',
      action: 'Stop using it',
    );
    if (!agreed || !context.mounted) return;
    await attempt(context, data.api.deleteRemoteConfig);
    await reload();
  }
}

/// Which key file and which parameter to use.
class _Choice extends StatefulWidget {
  const _Choice({
    required this.data,
    required this.remote,
    required this.onSaved,
  });

  final EnvData data;
  final RemoteConfig remote;
  final Future<void> Function() onSaved;

  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  late String? _key = widget.remote.projects.containsKey(widget.remote.key)
      ? widget.remote.key
      : widget.remote.projects.keys.first;
  late final _parameter = TextEditingController(
    text: widget.remote.parameter ?? 'in_app_messages',
  );

  @override
  void dispose() {
    _parameter.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await attempt(
      context,
      () => widget.data.api.saveRemoteConfig(_key!, _parameter.text.trim()),
      done: 'Saved. Nothing is sent to Firebase yet.',
    );
    await widget.onSaved();
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 300,
        child: DropdownButtonFormField<String>(
          initialValue: _key,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Key file'),
          items: [
            for (final MapEntry(key: name, value: project)
                in widget.remote.projects.entries)
              DropdownMenuItem(
                value: name,
                child: Text(
                  '$name (project $project)',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (key) => setState(() => _key = key),
        ),
      ),
      SizedBox(
        width: 300,
        child: TextField(
          controller: _parameter,
          decoration: const InputDecoration(labelText: 'Parameter name'),
        ),
      ),
      OutlinedButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}

/// Shows what would change in Firebase and sends it after a yes.
Future<void> pushToRemoteConfig(
  BuildContext context,
  EnvData data,
  int number,
) => showDialog(
  context: context,
  builder: (_) => _PushDialog(data: data, number: number),
);

class _PushDialog extends StatefulWidget {
  const _PushDialog({required this.data, required this.number});

  final EnvData data;
  final int number;

  @override
  State<_PushDialog> createState() => _PushDialogState();
}

class _PushDialogState extends State<_PushDialog> {
  /// A new one gets a new preview.
  Key _round = UniqueKey();
  RemotePreview? _preview;
  bool _busy = false;
  bool _done = false;
  Object? _error;

  Future<RemotePreview> _load() async {
    final preview = await widget.data.api.previewPush(widget.number);
    if (mounted) setState(() => _preview = preview);
    return preview;
  }

  Future<void> _push() async {
    // A second tap can come before the button is off.
    if (_busy || _done) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    Object? failure;
    try {
      await widget.data.api.push(widget.number, _preview!);
    } on ApiException catch (error) {
      failure = error;
      if (error.code case 'remote_changed' || 'stale') {
        final what = error.code == 'stale'
            ? 'the settings here or the published version'
            : 'Remote Config';
        failure =
            'Nothing was sent, because $what changed in the meantime. '
            'Check the new preview, then send again.';
        _preview = null;
        _round = UniqueKey();
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure;
      _done = failure == null;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Send version ${widget.number} to Firebase'),
    scrollable: true,
    content: SizedBox(
      width: 640,
      child: _done
          ? const NoticeBox(
              'Sent. Apps get it the next time they fetch Remote Config.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                if (_error case final error?)
                  NoticeBox('$error', isError: true),
                LoadView(
                  key: _round,
                  load: _load,
                  builder: (_, preview, _) => _PreviewText(preview),
                ),
              ],
            ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_done ? 'Close' : 'Cancel'),
      ),
      if (!_done)
        FilledButton(
          onPressed: _preview == null || _busy ? null : _push,
          child: Text(_busy ? 'Sending...' : 'Send to Firebase'),
        ),
    ],
  );
}

class _PreviewText extends StatelessWidget {
  const _PreviewText(this.preview);

  final RemotePreview preview;

  @override
  Widget build(BuildContext context) {
    final before = _parsed(preview.before);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(
          'This goes to the parameter ${preview.parameter} with the key file '
          '${preview.key}.',
        ),
        Text(
          !preview.parameterExists
              ? 'The parameter does not exist yet and will be created.'
              : preview.before == preview.after
              ? 'Firebase already has this version. Sending it changes nothing.'
              : 'This replaces the value of the parameter'
                    '${preview.group == null ? '' : ' in the group '
                              '${preview.group}'}.',
        ),
        if (preview.conditions.isNotEmpty)
          NoticeBox(
            'These conditions have a value of their own for this parameter. '
            'Apps they fit keep getting that value: '
            '${preview.conditions.join(', ')}.',
          ),
        Text(
          'Size of the whole Remote Config template afterwards: '
          '${formatNumber(preview.totalChars)} of '
          '${formatNumber(preview.limitChars)} characters.',
        ),
        if (before != null)
          ChangesView(before: before, after: _parsed(preview.after)),
        _RawText('Before', preview.before ?? 'No value'),
        _RawText('After', preview.after),
      ],
    );
  }

  /// Null when the old value is not a messages file.
  static Object? _parsed(String? text) {
    try {
      final value = jsonDecode(text ?? '');
      return value is Map || value is List ? value as Object : null;
    } on FormatException {
      return null;
    }
  }
}

class _RawText extends StatelessWidget {
  const _RawText(this.title, this.text);

  static const _limit = 5000;

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(title),
    childrenPadding: const EdgeInsets.all(12),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SelectableText(
        text.length <= _limit ? text : text.substring(0, _limit),
      ),
      // Laying out a very long text would freeze the page.
      if (text.length > _limit)
        Text('${formatNumber(text.length - _limit)} more characters.'),
    ],
  );
}
