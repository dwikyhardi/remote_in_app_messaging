import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/key_derivators/api.dart';
import 'package:pointycastle/key_derivators/argon2.dart';

import 'http.dart';

const int _memoryKiB = 19 * 1024;
const _passes = 2;
const _lanes = 1;
const _length = 32;

/// Checked when a username does not exist, so the answer takes as long as for
/// a wrong password. No password matches it.
final String _nobodysHash = _format(
  _memoryKiB,
  _passes,
  _lanes,
  Uint8List(16),
  Uint8List(_length),
);

Uint8List randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

/// Slow on purpose: use [PasswordWorker] from the server.
String hashPassword(String password) {
  final salt = randomBytes(16);
  return _format(
    _memoryKiB,
    _passes,
    _lanes,
    salt,
    _argon2id(password, salt, _memoryKiB, _passes, _lanes, _length),
  );
}

/// Slow on purpose: use [PasswordWorker] from the server.
bool verifyPassword(String password, String hash) {
  final parts = RegExp(
    r'^\$argon2id\$v=19\$m=(\d+),t=(\d+),p=(\d+)\$([^$]+)\$([^$]+)$',
  ).firstMatch(hash)!;
  final expected = _decode(parts[5]!);
  final actual = _argon2id(
    password,
    _decode(parts[4]!),
    int.parse(parts[1]!),
    int.parse(parts[2]!),
    int.parse(parts[3]!),
    expected.length,
  );
  return constantTimeEquals(actual, expected);
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

/// Hashes away from the thread that answers requests, one at a time, because
/// each run needs 19 MB of memory.
///
/// A caller is `trusted` when strangers must not be able to keep it out by
/// filling the queue. Their number is limited elsewhere.
class PasswordWorker {
  static const _maxWaiting = 8;

  Future<void> _last = Future.value();
  var _waiting = 0;

  /// Always trusted: only who knew the setup code or the old password may set
  /// a new one.
  Future<String> hash(String password) =>
      _next(() => _hashElsewhere(password), trusted: true);

  Future<bool> verify(String password, String? hash, {bool trusted = false}) =>
      _next(
        () => _verifyElsewhere(password, hash ?? _nobodysHash),
        trusted: trusted,
      );

  Future<T> _next<T>(
    Future<T> Function() job, {
    required bool trusted,
  }) async {
    if (!trusted && _waiting >= _maxWaiting) {
      throw const ApiError(
        429,
        'too_many_attempts',
        'Too many logins at the same time. Try again in a few seconds.',
        retryAfter: Duration(seconds: 2),
      );
    }
    _waiting++;
    final result = _last.then((_) => job());
    _last = result.then((_) {}, onError: (_) {});
    try {
      return await result;
    } finally {
      _waiting--;
    }
  }
}

// Outside the class, so the closure sent to the isolate holds nothing else.
Future<String> _hashElsewhere(String password) =>
    Isolate.run(() => hashPassword(password));

Future<bool> _verifyElsewhere(String password, String hash) =>
    Isolate.run(() => verifyPassword(password, hash));

Uint8List _argon2id(
  String password,
  Uint8List salt,
  int memoryKiB,
  int passes,
  int lanes,
  int length,
) {
  final argon2 = Argon2BytesGenerator()
    ..init(
      Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        salt,
        desiredKeyLength: length,
        iterations: passes,
        memory: memoryKiB,
        lanes: lanes,
      ),
    );
  final out = Uint8List(length);
  argon2.deriveKey(utf8.encode(password), 0, out, 0);
  return out;
}

String _format(
  int memoryKiB,
  int passes,
  int lanes,
  Uint8List salt,
  Uint8List hash,
) {
  String encode(List<int> bytes) => base64.encode(bytes).replaceAll('=', '');
  return '\$argon2id\$v=19\$m=$memoryKiB,t=$passes,p=$lanes'
      '\$${encode(salt)}\$${encode(hash)}';
}

Uint8List _decode(String text) => base64.decode(base64.normalize(text));
