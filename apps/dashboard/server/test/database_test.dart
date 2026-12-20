import 'dart:io';

import 'package:iam_dashboard_server/src/config.dart';
import 'package:iam_dashboard_server/src/database.dart';
import 'package:iam_dashboard_server/src/store.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Every row of every table that existed in version 1.
Map<String, List<List<Object?>>> contents(Database db) => {
  for (final table in [
    'users', 'sessions', 'apps', 'envs', 'messages', 'versions', 'tokens', //
  ])
    table: [for (final row in db.select('SELECT * FROM $table')) row.values],
};

/// The copies made before an upgrade, oldest first.
List<String> safetyCopies(String path) => [
  for (final file in File(path).parent.listSync())
    if (file.path.startsWith('$path.before-')) file.path,
]..sort();

void main() {
  test('upgrades a version 1 database and keeps all data', () {
    final path = '${tempFolder().path}/dashboard.db';
    final old = openDatabase(path, steps: migrations.take(1).toList());
    expect(old.userVersion, 1);
    expect(safetyCopies(path), isEmpty);
    final oldStore = Store(old)
      ..addApp('shop', 'Shop', [('production', 'Production')]);
    final added = oldStore.addMessage('shop', 'production', message('hello'));
    oldStore
      ..publish(
        'shop',
        'production',
        draftRev: added['rev'] as int,
        publishedNumber: null,
        note: 'First',
        by: 'sam',
      )
      ..addMessage('shop', 'production', message('draft-only'))
      ..addToken('shop', 'production', 'Phones');
    old
      ..execute(
        'INSERT INTO users (username, password_hash, created_at) '
        "VALUES ('sam', '$cheapHash', '2026-01-01T00:00:00.000Z')",
      )
      ..execute("INSERT INTO sessions VALUES ('hash', 1, 99)");
    final data = contents(old);
    expect(data.values, everyElement(isNotEmpty));
    old.close();

    final db = openDatabase(path);
    addTearDown(db.close);
    expect(db.userVersion, 2);
    expect(contents(db), data);

    final name = safetyCopies(path).single;
    expect(
      name.substring(path.length),
      matches(RegExp(r'^\.before-v2-\d{4}-\d\d-\d\dT\d{6}Z$')),
    );
    final copy = sqlite3.open(name, mode: OpenMode.readOnly);
    addTearDown(copy.close);
    expect(copy.userVersion, 1);
    expect(contents(copy), data);

    final store = Store(db);
    expect(store.remoteConfig('shop', 'production')['settings'], isNull);
    store.setRemoteConfig('shop', 'production', 'shop-key', 'messages');
    expect(store.pushSource('shop', 'production', 1).parameter, 'messages');
  });

  test('makes a new safety copy next to an earlier one', () {
    final path = '${tempFolder().path}/dashboard.db';
    final old = openDatabase(path, steps: migrations.take(1).toList());
    Store(old).addApp('shop', 'Shop', []);
    old.close();
    final earlier = [
      '$path.before-v2',
      '$path.before-v2-2026-01-01T000000Z',
    ];
    for (final name in earlier) {
      File(name).writeAsStringSync('earlier');
    }
    openDatabase(path).close();
    for (final name in earlier) {
      expect(File(name).readAsStringSync(), 'earlier');
    }
    final copy = sqlite3.open(
      safetyCopies(path).singleWhere((name) => !earlier.contains(name)),
      mode: OpenMode.readOnly,
    );
    addTearDown(copy.close);
    expect(Store(copy).apps(), hasLength(1));
  });

  test('a failed upgrade leaves the database at its old version', () {
    final path = '${tempFolder().path}/dashboard.db';
    final old = openDatabase(path, steps: migrations.take(1).toList());
    Store(old).addApp('shop', 'Shop', []);
    old.close();
    expect(
      () => openDatabase(
        path,
        steps: [
          migrations.first,
          'CREATE TABLE extra (id INTEGER); DELETE FROM apps; BROKEN;',
        ],
      ),
      throwsA(isA<SqliteException>()),
    );
    // A service that restarts again and again must not fill the disk.
    expect(safetyCopies(path), isEmpty);
    final db = openDatabase(path, steps: migrations.take(1).toList());
    addTearDown(db.close);
    expect(db.userVersion, 1);
    expect(Store(db).apps(), hasLength(1));
    expect(
      db.select("SELECT 1 FROM sqlite_schema WHERE name = 'extra'"),
      isEmpty,
    );
  });

  test('refuses a database from a newer program and does not touch it', () {
    final folder = tempFolder();
    final path = '${folder.path}/dashboard.db';
    openDatabase(
      path,
      steps: [...migrations, 'CREATE TABLE later (id)'],
    ).close();
    final bytes = File(path).readAsBytesSync();
    expect(
      () => openDatabase(path),
      throwsA(
        isA<CommandError>().having(
          (error) => error.message,
          'message',
          contains('newer version'),
        ),
      ),
    );
    expect(File(path).readAsBytesSync(), bytes);
    expect(
      folder.listSync().map((file) => file.path),
      isNot(contains(contains('before'))),
    );
  });

  test('a backup of a database in use opens and holds the data', () async {
    final dashboard = TestDashboard();
    await dashboard.withShop();
    await dashboard.ok('POST', '$shopProduction/draft/messages', {
      'json': message('hello'),
    });
    final target = '${dashboard.folder.path}/copy.db';
    copyDatabase(dashboard.config.databasePath, target);

    final copy = openDatabase(target);
    addTearDown(copy.close);
    expect(contents(copy), contents(dashboard.db));
    expect(Store(copy).draft('shop', 'production')['messages'], hasLength(1));

    final bytes = File(target).readAsBytesSync();
    expect(
      () => copyDatabase(dashboard.config.databasePath, target),
      throwsA(isA<CommandError>()),
    );
    expect(File(target).readAsBytesSync(), bytes);
  });

  test(
    'a folder it may not write to is named',
    () {
      final folder = tempFolder();
      final path = '${folder.path}/dashboard.db';
      openDatabase(path).close();
      void mode(String mode) =>
          Process.runSync('chmod', [mode, folder.path, path]);
      mode('500');
      addTearDown(() => mode('700'));
      final named = throwsA(
        isA<CommandError>().having(
          (error) => error.message,
          'message',
          allOf(contains(folder.path), contains('must own')),
        ),
      );
      expect(() => openDatabase(path), named);
      expect(() => lockDataFolder(folder.path), named);
      expect(() => lockDataFolder('${folder.path}/new'), named);
    },
    // Windows has no such rights, and root may write everywhere.
    testOn: '!windows',
  );

  test('logged SQLite errors hold no data', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('CREATE TABLE t (a TEXT UNIQUE)');
    void insert() => db.execute('INSERT INTO t VALUES (?)', ['secret']);
    insert();
    expect(
      insert,
      throwsA(
        predicate((error) => !describeError(error!).contains('secret')),
      ),
    );
  });
}
