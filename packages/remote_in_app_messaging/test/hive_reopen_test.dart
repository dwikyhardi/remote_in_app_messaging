import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';

void main() {
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('iam_hive_reopen_');
    Hive.init(folder.path);
  });
  tearDown(() async {
    IamService.instance?.dispose();
    await Hive.close();
    folder.deleteSync(recursive: true);
  });

  const seen = IamMessageState(impressions: 1);

  for (final (name, wipe) in [
    ('deleteFromDisk', Hive.deleteFromDisk),
    ('close', Hive.close),
  ]) {
    testWidgets('messages show after the app calls Hive.$name()', (
      tester,
    ) async {
      final host = Host([
        message(
          'twice',
          frequency: {'maxImpressions': 2, 'dismissBehavior': 'allow_retry'},
        ),
      ]);
      await pumpApp(tester, host);
      final store = (await tester.runAsync(HiveIamStateStore.open))!;
      final service = IamService.init(host, store: store);
      await tester.runAsync(() => store.write('twice', seen));

      await tester.runAsync(wipe);
      await tester.runAsync(() async => unawaited(service.onAppLaunch()));
      // The file work of Hive needs real time, more on a busy computer.
      for (var i = 0; i < 200 && find.byType(Dialog).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(host.errors, isEmpty);
      expect(find.byType(Dialog), findsOneWidget);
      // Closing keeps what was saved. Deleting starts again.
      expect(store.read('twice')!.impressions, name == 'close' ? 2 : 1);
    });
  }

  test('a write after Hive.close() keeps what was saved before', () async {
    final store = await HiveIamStateStore.open();
    await store.write('a', seen);
    await Hive.close();

    await store.mutate('a', (state) => state.copyWith(dismissed: true));

    expect(store.read('a'), seen.copyWith(dismissed: true));
  });

  test('two changes at the same time are both saved', () async {
    final store = await HiveIamStateStore.open();
    IamMessageState addOne(IamMessageState state) =>
        state.copyWith(impressions: state.impressions + 1);

    await Future.wait([store.mutate('a', addOne), store.mutate('a', addOne)]);

    expect(store.read('a')!.impressions, 2);
  });

  test('clear() after Hive.close() clears what was saved', () async {
    final store = await HiveIamStateStore.open();
    await store.write('a', seen);
    await Hive.close();

    await store.clear();

    expect(store.read('a'), isNull);
  });

  test('open() on a box that open() opened can reopen it too', () async {
    await HiveIamStateStore.open();
    final second = await HiveIamStateStore.open();
    await Hive.deleteFromDisk();

    await second.write('a', seen);

    expect(second.read('a'), seen);
  });

  group('a box the app opened', () {
    test('is used again once the app opens it again', () async {
      final store = HiveIamStateStore(
        await Hive.openBox<Map<dynamic, dynamic>>('iam_state'),
      );
      await store.write('a', seen);
      await Hive.close();
      await Hive.openBox<Map<dynamic, dynamic>>('iam_state');

      await store.mutate('a', (state) => state.copyWith(dismissed: true));

      expect(store.read('a'), seen.copyWith(dismissed: true));
    });

    test('is opened with reopen', () async {
      Future<Box<dynamic>> open() => Hive.openBox<dynamic>(
        'iam_state',
        encryptionCipher: HiveAesCipher(List.filled(32, 7)),
      );
      final store = HiveIamStateStore(await open(), reopen: open);
      await store.write('a', seen);
      await Hive.close();

      await store.mutate('a', (state) => state.copyWith(dismissed: true));

      expect(store.read('a'), seen.copyWith(dismissed: true));
    });

    test('is never opened without the settings of the app', () async {
      final cipher = HiveAesCipher(List.filled(32, 7));
      Future<Box<dynamic>> open() =>
          Hive.openBox<dynamic>('iam_state', encryptionCipher: cipher);
      await open();
      final store = await HiveIamStateStore.open();
      await store.write('a', seen);
      await Hive.close();

      await expectLater(
        store.write('b', seen),
        throwsA(
          isA<HiveError>().having(
            (error) => error.message,
            'message',
            contains('reopen'),
          ),
        ),
      );

      final box = await open();
      expect(HiveIamStateStore(box).read('a'), seen);
    });

    test('works with open() when it holds maps', () async {
      final box = await Hive.openBox<Map<dynamic, dynamic>>('iam_state');
      await HiveIamStateStore(box).write('a', seen);

      final store = await HiveIamStateStore.open();

      expect(store.read('a'), seen);
    });
  });
}
