const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _two(int number) => '$number'.padLeft(2, '0');

String _dateAndTime(DateTime time) =>
    '${time.day} ${_months[time.month - 1]} ${time.year}, '
    '${_two(time.hour)}:${_two(time.minute)}';

/// [time] in this browser's time zone, such as `20 Dec 2026, 14:05 (UTC+7)`.
String formatTime(DateTime time) {
  final local = time.toLocal();
  return '${_dateAndTime(local)} (${formatOffset(local.timeZoneOffset)})';
}

/// Such as `UTC`, `UTC+7` or `UTC-3:30`.
String formatOffset(Duration offset) {
  if (offset == Duration.zero) return 'UTC';
  final minutes = offset.inMinutes.abs();
  final rest = minutes % 60;
  return 'UTC${offset.isNegative ? '-' : '+'}${minutes ~/ 60}'
      '${rest == 0 ? '' : ':${_two(rest)}'}';
}

/// A date from a message. Without a zone the package reads it in the time zone
/// of each phone. Null when it is not a date.
String? formatMessageDate(Object? value) {
  final time = value is String ? DateTime.tryParse(value) : null;
  if (time == null) return null;
  return time.isUtc
      ? formatTime(time)
      : '${_dateAndTime(time)} (time zone of each phone)';
}

/// `1 message`, `2 messages`.
String count(int number, String one, [String? many]) =>
    '$number ${number == 1 ? one : many ?? '${one}s'}';

/// Such as `2026-01-31 16:00 (WIB, UTC+07:00)`.
String describeDate(String stored) {
  final date = DateTime.tryParse(stored);
  if (date == null) return stored;
  if (!date.isUtc) return '${_clock(date)}, in the time zone of each phone';
  final local = date.toLocal();
  final offset = local.timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  final sign = offset.isNegative ? '-' : '+';
  return '${_clock(local)} (${local.timeZoneName}, UTC$sign'
      '${_two(minutes ~/ 60)}:${_two(minutes % 60)})';
}

String _clock(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${_two(date.month)}-'
    '${_two(date.day)} ${_two(date.hour)}:${_two(date.minute)}'
    '${date.second == 0 ? '' : ':${_two(date.second)}'}';
