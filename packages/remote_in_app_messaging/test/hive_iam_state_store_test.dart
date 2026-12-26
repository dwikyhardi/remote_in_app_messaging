import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('iam_hive_test_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('logs error and returns null on corrupted entry', () async {
    final box = await Hive.openBox<dynamic>('iam_corrupt_test');
    await box.put('m1', <String, dynamic>{
      'impressions': 'not-an-int',
      'dismissed': 'nope',
      'ctaClicked': 'maybe',
    });

    final errors = <Object>[];
    final store = HiveIamStateStore(
      box,
      logError: (error, [stackTrace, context]) => errors.add(error),
    );

    final read = store.read('m1');
    expect(read, isNull);
    expect(errors, isNotEmpty);
  });

  for (final id in ['a' * 256, '語' * 100, 'a' * 255]) {
    test('an id of ${id.length} times ${id[0]} survives a restart', () async {
      const state = IamMessageState(impressions: 1);
      final store = await HiveIamStateStore.open();
      await store.write(id, state);
      await store.mutate(id, (s) => s.copyWith(dismissed: true));
      await Hive.close();

      final reopened = await HiveIamStateStore.open();

      expect(reopened.read(id), state.copyWith(dismissed: true));
      await reopened.delete(id);
      expect(reopened.read(id), isNull);
    });
  }
}
