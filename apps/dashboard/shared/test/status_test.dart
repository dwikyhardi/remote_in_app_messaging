import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:test/test.dart';

void main() {
  final start = DateTime.utc(2026);
  final end = DateTime.utc(2026, 2);
  final message = {
    'id': 'x',
    'startAt': start.toIso8601String(),
    'endAt': end.toIso8601String(),
  };
  const tick = Duration(microseconds: 1);

  test('never published', () {
    expect(messageStatus(null, start), MessageStatus.draft);
  });

  test('both bounds belong to the live time', () {
    expect(
      messageStatus(message, start.subtract(tick)),
      MessageStatus.scheduled,
    );
    expect(messageStatus(message, start), MessageStatus.live);
    expect(messageStatus(message, end), MessageStatus.live);
    expect(messageStatus(message, end.add(tick)), MessageStatus.ended);
  });

  test('no dates means live', () {
    expect(messageStatus({'id': 'x'}, start), MessageStatus.live);
  });

  test('off wins over dates', () {
    expect(
      messageStatus({...message, 'enabled': false}, start),
      MessageStatus.off,
    );
  });

  test('what apps cannot read is off', () {
    for (final broken in [
      <String, dynamic>{},
      {'id': 'x', 'enabled': 'yes'},
      {'id': 'x', 'startAt': 5},
      {'id': 'x', 'endAt': 'soon'},
      {'id': 'x', 'variants': 'none'},
    ]) {
      expect(messageStatus(broken, start), MessageStatus.off);
    }
  });
}
