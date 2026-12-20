import 'dart:convert';

import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';

import '../address.dart';
import '../api.dart';
import '../browser.dart';
import '../changes.dart';
import '../format.dart';
import '../shell.dart';
import '../widgets.dart';
import 'apps.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({required this.data, super.key});

  final EnvData data;

  @override
  Widget build(BuildContext context) {
    final app = data.app;
    final env = data.env;
    final api = data.dashboard.api;
    return PageBody(
      title: 'Settings',
      children: [
        Section(
          title: 'Download',
          children: [
            const Text('A JSON file you can keep or import somewhere else.'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _download(context, published: false),
                  child: const Text('Download the drafts'),
                ),
                OutlinedButton(
                  onPressed: data.draft.published == null
                      ? null
                      : () => _download(context, published: true),
                  child: const Text('Download what is published'),
                ),
              ],
            ),
          ],
        ),
        _Import(data: data),
        Section(
          title: 'Environment ${env.name}',
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _rename(
                    context,
                    'environment',
                    env.name,
                    (name) => data.api.update(name: name),
                  ),
                  child: const Text('Rename environment'),
                ),
                OutlinedButton(
                  onPressed: () => addEnvironment(context, data.dashboard, app),
                  child: const Text('Add an environment'),
                ),
                OutlinedButton(
                  onPressed: () => _delete(
                    context,
                    env.name,
                    env.slug,
                    'Apps that read ${data.readAddress} get an error at once. '
                    'The drafts, the history and the tokens are deleted too. '
                    'There is no way to get them back.',
                    data.api.delete,
                  ),
                  child: const Text('Delete environment'),
                ),
              ],
            ),
          ],
        ),
        Section(
          title: 'App ${app.name}',
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _rename(
                    context,
                    'app',
                    app.name,
                    (name) => api.renameApp(app.slug, name),
                  ),
                  child: const Text('Rename app'),
                ),
                OutlinedButton(
                  onPressed: () => _delete(
                    context,
                    app.name,
                    app.slug,
                    'This deletes ${count(app.envs.length, 'environment')} '
                    'with all drafts, history and tokens. Apps that read from '
                    'here get an error at once. There is no way to get '
                    'anything back.',
                    (typed) => api.deleteApp(app.slug, typed),
                  ),
                  child: const Text('Delete app'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _download(BuildContext context, {required bool published}) =>
      attempt(context, () async {
        final text = await data.api.export(published: published);
        downloadText(
          '${data.app.slug}-${data.env.slug}-'
          '${published ? 'published' : 'drafts'}.json',
          text,
        );
      });

  Future<void> _rename(
    BuildContext context,
    String what,
    String name,
    Future<void> Function(String name) rename,
  ) async {
    final done = await showForm(
      context,
      title: 'Rename $what',
      intro: 'The read address stays the same.',
      fields: [Field('Name', initial: name)],
      action: 'Rename',
      onSubmit: (values) => rename(values.single),
    );
    if (done) await data.refresh();
  }

  Future<void> _delete(
    BuildContext context,
    String name,
    String slug,
    String intro,
    Future<void> Function(String typed) delete,
  ) => showForm(
    context,
    title: 'Delete $name?',
    intro: intro,
    fields: [Field.typeToConfirm(slug)],
    action: 'Delete for good',
    onSubmit: (values) async {
      await delete(values.single);
      data.dashboard.open(Address.home);
    },
  );
}

/// Reads a messages file, shows what it would change, then stores it.
class _Import extends StatefulWidget {
  const _Import({required this.data});

  final EnvData data;

  @override
  State<_Import> createState() => _ImportState();
}

class _ImportState extends State<_Import> {
  final _pasted = TextEditingController();
  ({String name, String text})? _file;
  bool _replace = true;
  bool _busy = false;
  ApiException? _error;

  /// What [_text] holds, or a [FormatException]. Null when there is no text.
  Object? _parsed;

  Draft get _draft => widget.data.draft;

  String get _text => _file?.text ?? _pasted.text;

  @override
  void dispose() {
    _pasted.dispose();
    super.dispose();
  }

  void _read() => setState(() {
    _error = null;
    if (_text.trim().isEmpty) {
      _parsed = null;
      return;
    }
    try {
      _parsed = jsonDecode(_text);
    } on FormatException catch (error) {
      _parsed = error;
    }
  });

  Future<void> _choose() async {
    await attempt(context, () async {
      final file = await pickTextFile();
      if (file == null || !mounted) return;
      _file = file;
      _read();
    });
  }

  Future<void> _import() async {
    // A second tap can come before the button is off.
    if (_busy || _parsed == null) return;
    _busy = true;
    final agreed =
        !_replace || await mayReplaceDrafts(context, _draft, 'Importing this');
    if (!mounted) return;
    if (!agreed) {
      _busy = false;
      return;
    }
    setState(() {
      _error = null;
    });
    ApiException? failure;
    Draft? draft;
    try {
      draft = await widget.data.api.import(
        _text,
        replace: _replace,
        draftRev: _draft.draftRev,
      );
    } on ApiException catch (error) {
      failure = error;
      if (error.code == 'stale') {
        failure = const ApiException(
          'stale',
          'Nothing was imported, because somebody changed the drafts in the '
              'meantime. This page now shows the latest drafts. Check the '
              'changes, then import again.',
        );
        await widget.data.refresh();
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure;
      if (draft == null) return;
      _file = null;
      _pasted.clear();
      _parsed = null;
    });
    if (draft == null) return;
    widget.data.use(draft);
    notify(
      ScaffoldMessenger.of(context),
      'Imported. The drafts now hold '
      '${count(draft.messages.length, 'message')}. Apps do not change until '
      'you publish.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final parsed = _parsed;
    final isValid = parsed != null && parsed is! FormatException;
    return LeaveGuard(
      isUnsaved: _pasted.text.trim().isNotEmpty,
      child: Section(
        title: 'Import',
        children: [
          const Text(
            'Takes a messages file, for example one from Remote Config or from '
            'your app. It goes into the drafts; apps do not change until you '
            'publish.',
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file),
                label: const Text('Choose a file'),
                onPressed: _choose,
              ),
              if (_file case final file?) ...[
                Text(file.name),
                TextButton(
                  onPressed: () {
                    _file = null;
                    _read();
                  },
                  child: const Text('Use another text instead'),
                ),
              ],
            ],
          ),
          if (_file == null)
            TextField(
              controller: _pasted,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(labelText: 'Or paste the JSON'),
              onChanged: (_) => _read(),
            ),
          SegmentedButton(
            segments: const [
              ButtonSegment(value: true, label: Text('Replace the drafts')),
              ButtonSegment(value: false, label: Text('Add to the drafts')),
            ],
            selected: {_replace},
            onSelectionChanged: (choice) => setState(() {
              _replace = choice.single;
              _error = null;
            }),
          ),
          if (parsed is FormatException)
            NoticeBox(
              'This is not valid JSON${_place(parsed)}: ${parsed.message}',
              isError: true,
            ),
          if (_error case final error?) ...[
            NoticeBox('$error', isError: true),
            for (final issue in error.issues)
              Text(
                issue.path.isEmpty
                    ? issue.message
                    : '${issue.path}: ${issue.message}',
              ),
          ] else if (isValid)
            ..._outcome(parsed),
          FilledButton(
            onPressed: isValid && !_busy ? _import : null,
            child: Text(_busy ? 'Importing...' : 'Import into the drafts'),
          ),
        ],
      ),
    );
  }

  /// What the drafts would become.
  List<Widget> _outcome(Object parsed) {
    final list = parsed is Map ? parsed['messages'] : parsed;
    if (list is! List) {
      return const [
        NoticeBox(
          'This JSON has no list of messages, so it is probably another kind '
          'of file.',
          isError: true,
        ),
      ];
    }
    final errors = checkMessages(
      list,
    ).where((issue) => issue.level == IssueLevel.error);
    final after = _replace ? parsed : _draft.documentWith(list);
    final noChange = diffDocuments(_draft.document, after).isEmpty;
    return [
      Text(
        noChange
            ? 'The drafts already hold exactly this.'
            : 'This is what changes in the drafts:',
      ),
      ChangesView(before: _draft.document, after: after),
      if (errors.isNotEmpty) ...[
        Text(
          '${count(errors.length, 'problem')} to fix before you can publish:',
        ),
        for (final issue in errors) Text('${issue.path}: ${issue.message}'),
      ],
    ];
  }

  /// Such as ` (line 3, column 14)`.
  String _place(FormatException error) {
    final offset = error.offset;
    if (offset == null || offset > _text.length) return '';
    final before = _text.substring(0, offset).split('\n');
    return ' (line ${before.length}, column ${before.last.length + 1})';
  }
}
