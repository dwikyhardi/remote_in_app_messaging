import 'checks.dart';

/// What a message is doing for app users right now.
enum MessageStatus { draft, scheduled, live, ended, off }

/// Status of the *published* copy of a message. [published] is null when the
/// message has never been published, which makes it a draft.
MessageStatus messageStatus(Map<String, dynamic>? published, DateTime now) {
  if (published == null) return .draft;
  // Apps skip a message they cannot read, so it is as good as switched off.
  if (checkMessage(published).any((issue) => issue.level == .error)) {
    return .off;
  }
  if (published['enabled'] == false) return .off;
  final startAt = DateTime.tryParse(published['startAt'] as String? ?? '');
  final endAt = DateTime.tryParse(published['endAt'] as String? ?? '');
  if (startAt != null && now.isBefore(startAt)) return .scheduled;
  if (endAt != null && now.isAfter(endAt)) return .ended;
  return .live;
}
