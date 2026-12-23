import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'database.dart';
import 'http.dart';
import 'passwords.dart';
import 'store.dart';

typedef Session = ({
  String tokenHash,
  int userId,
  String username,
  String passwordHash,
});

/// Accounts and logins.
class Auth {
  Auth(
    this._db, {
    required this.sessionDays,
    this._now = DateTime.now,
  }) : _byAddress = AttemptLimiter(5, _now),
       _byName = AttemptLimiter(30, _now) {
    if (setupRequired) {
      setupCode = base64Url.encode(randomBytes(18));
    }
  }

  final Database _db;
  final int sessionDays;
  final DateTime Function() _now;
  final AttemptLimiter _byAddress;
  final AttemptLimiter _byName;
  final _passwords = PasswordWorker();

  /// Where somebody logged in since the start. The limit per name and a full
  /// password queue do not count there, or strangers could lock the owner out.
  final _knownAddresses = <String>{};

  /// Proves that whoever makes the first account can read the server's output.
  /// Null once there is an account.
  String? setupCode;

  bool get setupRequired => _db.select('SELECT 1 FROM users LIMIT 1').isEmpty;

  /// Makes the first account. Returns the value for the login cookie.
  Future<String> setUp(
    String address,
    String code,
    String username,
    String password,
  ) async {
    final expected = setupCode;
    if (expected == null || !setupRequired) throw _setupDone;
    final hash = await _byAddress.guard(address, () async {
      if (!constantTimeEquals(utf8.encode(code), utf8.encode(expected))) {
        throw const ApiError(
          401,
          'wrong_setup_token',
          'The setup code is wrong. The server printed it when it started.',
        );
      }
      _checkUsername(username);
      checkPassword('password', password);
      return await _passwords.hash(password);
    });
    final userId = transaction(_db, () {
      if (!setupRequired) throw _setupDone;
      _db.execute(
        'INSERT INTO users (username, password_hash, created_at) '
        'VALUES (?, ?, ?)',
        [username, hash, _now().toUtc().toIso8601String()],
      );
      return _db.lastInsertRowId;
    });
    setupCode = null;
    return _newSession(address, userId, hash);
  }

  Future<String> logIn(String address, String username, String password) async {
    // Nobody has such a name, and counting it would keep it in memory.
    if (username.length > _maxUsernameLength) throw _wrongCredentials;
    final known = _knownAddresses.contains(address);
    Future<String> attempt() async {
      final user = _db.select(
        'SELECT id, password_hash FROM users WHERE username = ?',
        [username],
      ).firstOrNull;
      final hash = user?['password_hash'] as String?;
      final matches = await _passwords.verify(password, hash, trusted: known);
      if (user == null || !matches) throw _wrongCredentials;
      return _newSession(address, user['id'] as int, hash!);
    }

    return await _byAddress.guard(
      address,
      () => known ? attempt() : _byName.guard(username.toLowerCase(), attempt),
    );
  }

  Future<void> changePassword(
    String address,
    Session session,
    String current,
    String next,
  ) async {
    checkPassword('next', next);
    final hash = await _byAddress.guard(address, () async {
      if (!await _passwords.verify(
        current,
        session.passwordHash,
        trusted: true,
      )) {
        throw _wrongCredentials;
      }
      return await _passwords.hash(next);
    });
    transaction(_db, () {
      _db.execute(
        'UPDATE users SET password_hash = ? WHERE id = ? AND password_hash = ?',
        [hash, session.userId, session.passwordHash],
      );
      // Somebody else changed it while this one was being checked.
      if (_db.updatedRows == 0) throw _wrongCredentials;
      _db.execute(
        'DELETE FROM sessions WHERE user_id = ? AND token_hash != ?',
        [
          session.userId,
          session.tokenHash,
        ],
      );
    });
  }

  Session? session(String? token) {
    if (token == null) return null;
    final row = _db.select(
      'SELECT s.token_hash, u.id, u.username, u.password_hash '
      'FROM sessions s JOIN users u ON u.id = s.user_id '
      'WHERE s.token_hash = ? AND s.expires_at > ?',
      [sha256Hex(token), _now().millisecondsSinceEpoch],
    ).firstOrNull;
    if (row == null) return null;
    return (
      tokenHash: row['token_hash'] as String,
      userId: row['id'] as int,
      username: row['username'] as String,
      passwordHash: row['password_hash'] as String,
    );
  }

  void logOut(Session session) => _db.execute(
    'DELETE FROM sessions WHERE token_hash = ?',
    [session.tokenHash],
  );

  String _newSession(String address, int userId, String passwordHash) {
    final token = base64Url.encode(randomBytes(32)).replaceAll('=', '');
    final now = _now();
    transaction(_db, () {
      _db.execute('DELETE FROM sessions WHERE expires_at <= ?', [
        now.millisecondsSinceEpoch,
      ]);
      // The password may have changed while the old one was being checked.
      _db.execute(
        'INSERT INTO sessions (token_hash, user_id, expires_at) '
        'SELECT ?, id, ? FROM users WHERE id = ? AND password_hash = ?',
        [
          sha256Hex(token),
          now.add(Duration(days: sessionDays)).millisecondsSinceEpoch,
          userId,
          passwordHash,
        ],
      );
      if (_db.updatedRows == 0) throw _wrongCredentials;
    });
    _knownAddresses.add(address);
    return token;
  }

  static const _wrongCredentials = ApiError(
    401,
    'wrong_credentials',
    'The username or password is wrong.',
  );

  static const _setupDone = ApiError(
    409,
    'setup_done',
    'The first account already exists. Log in instead.',
  );
}

const _maxUsernameLength = 64;

void _checkUsername(String username) {
  if (username.trim() != username ||
      username.isEmpty ||
      username.length > _maxUsernameLength ||
      username.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw ApiError.field(
      'username',
      'A username needs 1 to 64 characters, without spaces around it.',
    );
  }
}

void checkPassword(String field, String password) {
  if (password.runes.length < 12 || password.runes.length > 256) {
    throw ApiError.field(field, 'A password needs 12 to 256 characters.');
  }
}

/// Sets a new password and ends all logins of [username]. Returns false when
/// there is no such user.
bool resetPassword(Database db, String username, String hash) =>
    transaction(db, () {
      db
        ..execute(
          'DELETE FROM sessions WHERE user_id IN '
          '(SELECT id FROM users WHERE username = ?)',
          [username],
        )
        ..execute('UPDATE users SET password_hash = ? WHERE username = ?', [
          hash,
          username,
        ]);
      return db.updatedRows > 0;
    });

/// What counts as one visitor: an IPv4 address, or the IPv6 /64 network that
/// one connection usually has to itself. Null when [text] is no address.
String? addressKey(String text) {
  // Some proxies write 203.0.113.9:50001 or [2001:db8::1]:443.
  final parts = RegExp(r'^(?:\[(.+)\]|([\d.]+))(?::\d+)?$').firstMatch(text);
  final bytes = InternetAddress.tryParse(
    parts?[1] ?? parts?[2] ?? text,
  )?.rawAddress;
  if (bytes == null || bytes.length == 4) return bytes?.join('.');
  final isMappedIPv4 =
      bytes.take(10).every((byte) => byte == 0) &&
      bytes[10] == 0xFF &&
      bytes[11] == 0xFF;
  return (isMappedIPv4 ? bytes.skip(12) : bytes.take(8)).join('.');
}

/// Counts failures per key for 15 minutes, in memory.
class AttemptLimiter {
  AttemptLimiter(this.limit, this._now);

  static const _window = Duration(minutes: 15);
  static const _maxKeys = 10000;

  final int limit;
  final DateTime Function() _now;

  // The keys used last are at the end, so a flood of new ones pushes out the
  // oldest.
  final _attempts = <String, ({int count, DateTime until})>{};

  int get length => _attempts.length;

  /// Runs [attempt], and counts it when its answer is 401.
  Future<T> guard<T>(String key, Future<T> Function() attempt) async {
    take(key);
    var wrong = false;
    try {
      return await attempt();
    } on ApiError catch (error) {
      wrong = error.status == 401;
      rethrow;
    } finally {
      if (!wrong) _giveBack(key);
    }
  }

  /// Counts an attempt before its result is known, so that many guesses at the
  /// same moment cannot pass together.
  void take(String key) {
    final now = _now();
    _attempts.removeWhere((_, entry) => !now.isBefore(entry.until));
    final entry = _attempts.remove(key) ?? (count: 0, until: now.add(_window));
    final refused = entry.count >= limit;
    if (_attempts.length >= _maxKeys) _attempts.remove(_attempts.keys.first);
    _attempts[key] = refused
        ? entry
        : (count: entry.count + 1, until: entry.until);
    if (refused) {
      throw ApiError(
        429,
        'too_many_attempts',
        'Too many wrong attempts. Wait a few minutes and try again.',
        retryAfter: entry.until.difference(now),
      );
    }
  }

  /// Forgets one attempt that was not a failure.
  void _giveBack(String key) {
    final entry = _attempts[key];
    if (entry == null) return;
    if (entry.count <= 1) {
      _attempts.remove(key);
    } else {
      _attempts[key] = (count: entry.count - 1, until: entry.until);
    }
  }
}
