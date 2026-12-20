import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../format.dart';
import '../shell.dart';
import '../widgets.dart';
import 'remote_config.dart';

/// How apps get the published messages.
class DeliveryPage extends StatelessWidget {
  const DeliveryPage({required this.data, super.key});

  final EnvData data;

  @override
  Widget build(BuildContext context) {
    final env = data.env;
    return PageBody(
      title: 'Delivery',
      children: [
        Section(
          title: 'Read address',
          children: [
            Text(
              'Apps load the published messages of ${env.name} here. Drafts '
              'are never part of it.',
            ),
            CopyBox('${data.readAddress}', label: 'read address'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ask for a read token'),
              subtitle: Text(
                env.requireToken
                    ? 'Only apps that send a token from the list below can '
                          'read the messages.'
                    : 'Anyone who knows the address can read the messages.',
              ),
              value: env.requireToken,
              onChanged: (on) => _requireToken(context, on: on),
            ),
          ],
        ),
        _Tokens(data: data),
        Section(
          title: 'In your app',
          children: [
            const Text(
              'Return the messages from loadMessagesJson in your '
              'IamHostBindings. This uses the http package:',
            ),
            CopyBox(_sample(), label: 'code'),
          ],
        ),
        RemoteConfigSection(data: data),
      ],
    );
  }

  Future<void> _requireToken(BuildContext context, {required bool on}) async {
    if (on) {
      final agreed = await confirm(
        context,
        title: 'Ask for a read token?',
        text:
            'Apps that do not send a token stop getting messages at once. '
            'Make a token and put it into your app first.',
        action: 'Ask for a token',
      );
      if (!agreed || !context.mounted) return;
    }
    await attempt(context, () => data.api.update(requireToken: on));
    await data.refresh();
  }

  String _sample() {
    final headers = data.env.requireToken
        ? "\n    headers: {'Authorization': 'Bearer YOUR_READ_TOKEN'},"
        : '';
    return '''
@override
Future<String> loadMessagesJson() async {
  final response = await http.get(
    Uri.parse('${data.readAddress}'),$headers
  );
  if (response.statusCode != 200) {
    throw Exception('Loading messages failed: \${response.statusCode}');
  }
  return response.body;
}''';
  }
}

class _Tokens extends StatefulWidget {
  const _Tokens({required this.data});

  final EnvData data;

  @override
  State<_Tokens> createState() => _TokensState();
}

class _TokensState extends State<_Tokens> {
  /// A new token is on screen and was not copied yet.
  bool _isUncopied = false;

  EnvData get data => widget.data;

  @override
  Widget build(BuildContext context) => LeaveGuard(
    isUnsaved: _isUncopied,
    child: LoadView(
      load: data.api.tokens,
      builder: (context, tokens, reload) => Section(
        title: 'Read tokens',
        children: [
          Text(
            data.env.requireToken
                ? 'An app sends one of these to read the messages.'
                : 'Apps need these only when you turn on "Ask for a read '
                      'token".',
          ),
          if (tokens.isEmpty) const Text('There are no tokens yet.'),
          for (final token in tokens)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.key_outlined),
              title: Text(token.name),
              subtitle: Text('Made ${formatTime(token.createdAt)}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete the token ${token.name}',
                onPressed: () => _delete(context, token, reload),
              ),
            ),
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Make a token'),
            onPressed: () => _create(context, reload),
          ),
        ],
      ),
    ),
  );

  Future<void> _create(
    BuildContext context,
    Future<void> Function() reload,
  ) async {
    ReadToken? made;
    await showForm(
      context,
      title: 'Make a read token',
      fields: const [
        Field('Name', help: 'Says who uses it, such as Android app.'),
      ],
      action: 'Make token',
      onSubmit: (values) async {
        made = await data.api.createToken(values.single);
      },
    );
    final token = made;
    if (token == null) return;
    if (context.mounted) {
      setState(() => _isUncopied = true);
      await showDialog<void>(
        context: context,
        // A wrong tap must not lose a token that is shown only once.
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text('Token ${token.name}'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                const Text('Copy it now. It is shown only this once.'),
                CopyBox(
                  token.token!,
                  label: 'token',
                  onCopied: () {
                    if (mounted) setState(() => _isUncopied = false);
                  },
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => _close(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      if (mounted) setState(() => _isUncopied = false);
    }
    await reload();
  }

  Future<void> _close(BuildContext dialog) async {
    final agreed =
        !_isUncopied ||
        await confirm(
          dialog,
          title: 'Close without copying?',
          text:
              'You did not use the copy button. The token is shown only this '
              'once, and there is no way to see it again.',
          action: 'Close without copying',
          cancel: 'Go back',
        );
    if (agreed && dialog.mounted) Navigator.pop(dialog);
  }

  Future<void> _delete(
    BuildContext context,
    ReadToken token,
    Future<void> Function() reload,
  ) async {
    final agreed = await confirm(
      context,
      title: 'Delete the token ${token.name}?',
      text: data.env.requireToken
          ? 'Apps that use it stop getting messages at once.'
          : 'Apps can no longer use it.',
      action: 'Delete',
    );
    if (!agreed || !context.mounted) return;
    await attempt(
      context,
      () => data.api.deleteToken(token.id),
      done: 'The token ${token.name} is deleted.',
    );
    await reload();
  }
}
