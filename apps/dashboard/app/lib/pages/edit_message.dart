import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../editor/message_editor.dart';
import '../messages.dart';
import '../shell.dart';
import '../widgets.dart';

class EditMessagePage extends StatelessWidget {
  const EditMessagePage({required this.data, required this.id, super.key});

  final EnvData data;
  final String id;

  @override
  Widget build(BuildContext context) {
    final message = data.draft.find(id);
    if (message == null) {
      return EmptyPage(
        'There is no message with the id $id in the drafts. '
        'It may have been deleted or renamed.',
        action: 'Show all messages',
        onAction: () => data.go('messages'),
      );
    }
    return _Editor(data: data, id: id, rev: message.rev, initial: message.json);
  }
}

/// Picks a layout first, then edits a small message that already works.
class NewMessagePage extends StatelessWidget {
  const NewMessagePage({required this.data, required this.layout, super.key});

  final EnvData data;
  final String? layout;

  @override
  Widget build(BuildContext context) {
    if (layoutNames.containsKey(layout)) {
      return _Editor(
        data: data,
        initial: newMessage(
          layout!,
          freeId('new-message', takenIds(data.draft)),
        ),
      );
    }
    return PageBody(
      title: 'New message',
      children: [
        const Text('How should it look? You can change this later.'),
        for (final MapEntry(:key, value: (icon, text)) in _layouts.entries)
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(icon),
              title: Text(layoutNames[key]!),
              subtitle: Text(text),
              onTap: () => data.go('new', key),
            ),
          ),
      ],
    );
  }
}

const Map<String, (IconData, String)> _layouts = {
  'modal': (
    Icons.web_asset,
    'A box in the middle of the screen with a title, text and buttons.',
  ),
  'bottom_sheet': (
    Icons.call_to_action_outlined,
    'A panel that slides up from the bottom and can be swiped away.',
  ),
  'fullscreen': (
    Icons.fullscreen,
    'Covers the whole screen. Give it a button, so that people can leave.',
  ),
  'image_only_modal': (
    Icons.image_outlined,
    'One picture in the middle of the screen. You need the address of one.',
  ),
};

class _Editor extends StatefulWidget {
  const _Editor({
    required this.data,
    required this.initial,
    this.id,
    this.rev,
  });

  final EnvData data;
  final Json initial;

  /// Both null for a message that is not saved yet.
  final String? id;
  final int? rev;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  // Kept from when the page opened, whatever the draft becomes meanwhile.
  late final Json _initial = widget.initial;
  late int? _rev = widget.rev;

  Future<void> _save(Json message) async {
    final api = widget.data.api;
    final rev = _rev;
    try {
      if (rev == null) return await api.addMessage(message);
      await api.saveMessage(widget.id!, rev, message);
    } on ApiException catch (error) {
      if (error.code == 'login_required') {
        // People read this after they logged in again.
        throw ApiException(error.code, 'Your login had ended. Save again.');
      }
      final isGone = error.code == 'stale' || error.code == 'not_found';
      if (rev == null || !isGone) rethrow;
      final now = (await api.draft()).find(widget.id!);
      _rev = now?.rev;
      throw ApiException(
        error.code,
        now == null
            ? 'Somebody deleted or renamed this message while you were '
                  'editing. Your changes are still here. Save again to add it '
                  'as a new message.'
            : 'Somebody else saved this message while you were editing. Your '
                  'changes are still here. Save again to replace theirs, or '
                  'cancel to keep theirs.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => MessageEditor(
    initial: _initial,
    takenIds: {
      for (final message in widget.data.draft.messages)
        if (message.id != widget.id) message.id,
    },
    publishedIds: publishedOnlyIds(widget.data.draft),
    preview: widget.data.dashboard.preview,
    onSave: _save,
    onClose: () =>
        widget.data.dashboard.open(widget.data.address.to('messages')),
  );
}
