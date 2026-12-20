import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';

import 'api.dart';
import 'editor/words.dart';

/// Helpers that read raw messages. A draft may hold anything, so nothing here
/// assumes that a field exists or has the right type.

// The same words as in the editor.
final Map<String, String> layoutNames = messageWords.fields['layout']!.choices;
final Map<String, String> triggerNames =
    messageWords.fields['trigger']!.fields['type']!.choices;

const Map<MessageStatus, String> statusNames = {
  MessageStatus.draft: 'Draft',
  MessageStatus.scheduled: 'Scheduled',
  MessageStatus.live: 'Live',
  MessageStatus.ended: 'Ended',
  MessageStatus.off: 'Off',
};

/// The messages of a published file, which is a map or a bare list.
List<Json> messagesOf(Object? document) {
  final list = document is Map ? document['messages'] : document;
  return list is List ? [...list.whereType<Json>()] : [];
}

Map<String, Json> messagesById(Object? document) => {
  for (final message in messagesOf(document))
    if (message['id'] case final String id) id: message,
};

Iterable<Map<dynamic, dynamic>> _contents(Json message) sync* {
  final variants = message['variants'];
  if (variants is! List) return;
  for (final variant in variants) {
    if (variant case {'content': final Map<dynamic, dynamic> content}) {
      yield content;
    }
  }
}

/// What to call a message in a list: its first title, or else its text.
String titleOf(Json message) {
  for (final field in ['title', 'body']) {
    for (final content in _contents(message)) {
      if (content[field] case final String text when text.trim().isNotEmpty) {
        return text.trim();
      }
    }
  }
  return '';
}

// What the package uses when a field is missing or null. A value of the wrong
// type stays as it is.

Object? layoutOf(Json message) => message['layout'] ?? 'modal';

/// Null when the trigger is not an object.
Object? triggerOf(Json message) => switch (message['trigger']) {
  null => 'on_launch',
  final Map<dynamic, dynamic> trigger => trigger['type'] ?? 'on_launch',
  _ => null,
};

bool isOn(Json message) => message['enabled'] != false;

/// What the user looks for in the message list.
class MessageFilter {
  String text = '';
  MessageStatus? status;
  String? layout;
  String? trigger;

  bool get isEmpty =>
      text.trim().isEmpty &&
      status == null &&
      layout == null &&
      trigger == null;

  bool fits(Json message, MessageStatus status) {
    if (this.status != null && this.status != status) return false;
    if (layout != null && layoutOf(message) != layout) return false;
    if (trigger != null && triggerOf(message) != trigger) return false;
    final wanted = text.trim().toLowerCase();
    if (wanted.isEmpty) return true;
    return [
      message['id'],
      for (final content in _contents(message)) ...[
        content['title'],
        content['body'],
      ],
    ].any((part) => part is String && part.toLowerCase().contains(wanted));
  }
}

/// How many things publishing [draft] would change. Zero means everything is
/// published.
int unpublishedCount(Draft draft) {
  final diff = diffDocuments(draft.published?.document, draft.document);
  return diff.added.length +
      diff.removed.length +
      diff.changed.length +
      (diff.reordered ? 1 : 0) +
      (diff.settings.isEmpty ? 0 : 1);
}

/// Every id that is taken, in the drafts or in what apps read now. Phones
/// remember messages by id, so a new message must not reuse a published one.
Set<String> takenIds(Draft draft) => {
  for (final message in draft.messages) message.id,
  ...messagesById(draft.published?.document).keys,
};

/// Published ids that are free in the drafts. Phones that saw such a message
/// would take a new one with the same id for the old one.
Set<String> publishedOnlyIds(Draft draft) =>
    messagesById(draft.published?.document).keys.toSet()
      ..removeAll([for (final message in draft.messages) message.id]);

/// [wanted], or [wanted] with the first free number behind it.
String freeId(String wanted, Set<String> taken) {
  if (!taken.contains(wanted)) return wanted;
  var number = 2;
  while (taken.contains('$wanted-$number')) {
    number++;
  }
  return '$wanted-$number';
}

/// A small message that works, to start from.
Json newMessage(String layout, String id) => {
  'id': id,
  'enabled': true,
  'layout': layout,
  'trigger': {'type': 'on_launch'},
  'frequency': {'maxImpressions': 1, 'dismissBehavior': 'do_not_show_again'},
  'variants': [
    {
      'weight': 100,
      'content': layout == 'image_only_modal'
          // Left empty so that the checks ask for a picture.
          ? {'imageUrl': ''}
          : {
              'title': 'Title of your message',
              'body': 'Say in one or two sentences what is new.',
              'primaryCta': {'label': 'OK', 'action': 'close'},
            },
    },
  ],
};
