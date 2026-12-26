import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'config.dart';
import 'permissions.dart';

/// Each entry moves the database one version up. Never change an entry that
/// was released: add a new one.
const migrations = [
  '''
CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
) WITHOUT ROWID;
CREATE TABLE apps (
  id INTEGER PRIMARY KEY,
  slug TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL
);
-- settings is the document with an empty "messages" list in its place, or null
-- when the document is a bare list.
CREATE TABLE envs (
  id INTEGER PRIMARY KEY,
  app_id INTEGER NOT NULL REFERENCES apps ON DELETE CASCADE,
  slug TEXT NOT NULL,
  name TEXT NOT NULL,
  require_token INTEGER NOT NULL DEFAULT 0,
  draft_rev INTEGER NOT NULL DEFAULT 1,
  settings TEXT,
  UNIQUE (app_id, slug)
);
-- rev is the draft_rev of the last change, so a message that was deleted and
-- made again never gets an old value back.
CREATE TABLE messages (
  env_id INTEGER NOT NULL REFERENCES envs ON DELETE CASCADE,
  id TEXT NOT NULL,
  position INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  updated_at TEXT NOT NULL,
  json TEXT NOT NULL,
  PRIMARY KEY (env_id, id)
);
CREATE TABLE versions (
  env_id INTEGER NOT NULL REFERENCES envs ON DELETE CASCADE,
  number INTEGER NOT NULL,
  kind TEXT NOT NULL,
  source_number INTEGER,
  note TEXT NOT NULL,
  created_at TEXT NOT NULL,
  created_by TEXT NOT NULL,
  message_count INTEGER NOT NULL,
  etag TEXT NOT NULL,
  document TEXT NOT NULL,
  PRIMARY KEY (env_id, number)
);
CREATE TABLE tokens (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  env_id INTEGER NOT NULL REFERENCES envs ON DELETE CASCADE,
  name TEXT NOT NULL,
  created_at TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE
);
''',
  '''
CREATE TABLE remote_config (
  env_id INTEGER PRIMARY KEY REFERENCES envs ON DELETE CASCADE,
  key TEXT NOT NULL,
  parameter TEXT NOT NULL,
  pushed_number INTEGER,
  pushed_at TEXT,
  pushed_by TEXT
);
''',
];

/// Makes sure that only one server uses [folder], because each keeps published
/// messages in memory. Close the file to let go. The system does that when the
/// program ends, also after a crash.
RandomAccessFile lockDataFolder(String folder) {
  final RandomAccessFile file;
  try {
    Directory(folder).createSync(recursive: true);
    file = File(p.join(folder, 'dashboard.lock'))
        .openSync(mode: FileMode.append);
  } on FileSystemException catch (error) {
    throw _cannotWrite(folder, error.osError?.message ?? error.message);
  }
  try {
    return file..lockSync();
  } on FileSystemException catch (error) {
    file.closeSync();
    throw CommandError(
      'Another dashboard is already running with the data folder $folder. '
      'Stop it first, or set IAM_DATA_DIR to another folder. '
      '(${error.osError?.message ?? error.message})',
    );
  }
}

CommandError _cannotWrite(String folder, String reason) => CommandError(
  'Cannot write to the data folder $folder: $reason. The user that runs the '
  'dashboard must own the folder and everything in it. Change the owner, or '
  'set IAM_DATA_DIR to another folder.',
);

/// Opens the database at [path], creating or upgrading it to the newest
/// version of [steps].
Database openDatabase(String path, {List<String> steps = migrations}) {
  try {
    return _openDatabase(path, steps);
  } on SqliteException catch (error) {
    if (error.resultCode == SqlError.SQLITE_CANTOPEN ||
        error.resultCode == SqlError.SQLITE_READONLY) {
      throw _cannotWrite(p.dirname(path), error.message);
    }
    rethrow;
  }
}

Database _openDatabase(String path, List<String> steps) {
  // One that was put back from a backup can have any rights.
  for (final end in const ['', '-wal', '-shm']) {
    makePrivate('$path$end');
  }
  String? copy;
  final file = File(path);
  if (file.existsSync() && file.lengthSync() > 0) {
    // Read-only first, so a database this program must not touch stays as is.
    final version = _version(path, OpenMode.readOnly);
    if (version > steps.length) {
      throw CommandError(
        'The database $path was made by a newer version of this program. '
        'Start that version, or put back an older copy of the database.',
      );
    }
    if (version > 0 && version < steps.length) {
      final time = DateTime.now().toUtc().toIso8601String();
      copy =
          '$path.before-v${steps.length}-'
          '${time.substring(0, 19).replaceAll(':', '')}Z';
      copyDatabase(path, copy);
    }
  }
  final db = sqlite3.open(path);
  try {
    db
      ..execute('PRAGMA busy_timeout = 5000')
      ..execute('PRAGMA journal_mode = WAL')
      // A publish that was confirmed must survive a power cut.
      ..execute('PRAGMA synchronous = FULL')
      ..execute('PRAGMA foreign_keys = ON');
    transaction(db, () {
      for (var v = db.userVersion; v < steps.length; v++) {
        db
          ..execute(steps[v])
          ..execute('PRAGMA user_version = ${v + 1}');
      }
    });
    return db;
  } catch (_) {
    db.close();
    // Nothing was changed, and each new try would leave one more copy.
    if (copy != null) File(copy).deleteSync();
    rethrow;
  }
}

int _version(String path, OpenMode mode) {
  final db = sqlite3.open(path, mode: mode);
  try {
    db.execute('PRAGMA busy_timeout = 5000');
    return db.userVersion;
  } finally {
    db.close();
  }
}

/// Writes a complete copy of the database, also while a server uses it. The
/// file only gets its final name when it is whole.
void copyDatabase(String from, String to) {
  if (FileSystemEntity.typeSync(to) != FileSystemEntityType.notFound) {
    throw CommandError('$to already exists. Choose another name.');
  }
  final unfinished = File('$to.unfinished');
  if (unfinished.existsSync()) unfinished.deleteSync();
  final db = sqlite3.open(from, mode: OpenMode.readWrite);
  try {
    db
      ..execute('PRAGMA busy_timeout = 5000')
      ..execute('VACUUM INTO ?', [unfinished.path]);
  } catch (_) {
    // Such as a full disk, which half a copy would keep full.
    if (unfinished.existsSync()) unfinished.deleteSync();
    rethrow;
  } finally {
    db.close();
  }
  unfinished.openSync(mode: FileMode.append)
    ..flushSync()
    ..closeSync();
  unfinished.renameSync(to);
}

/// Runs [body] so that either everything it wrote is kept, or nothing.
T transaction<T>(Database db, T Function() body) {
  db.execute('BEGIN IMMEDIATE');
  try {
    final result = body();
    db.execute('COMMIT');
    return result;
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

/// What to log about [error]. SQLite errors print their parameters, which can
/// be password hashes or whole messages.
String describeError(Object error) => error is SqliteException
    ? 'SQLite error ${error.extendedResultCode}: ${error.message}'
    : '$error';
