import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';

class _Folders extends PathProviderPlatform {
  _Folders(this.path);

  final String? path;
  int asked = 0;

  @override
  Future<String?> getApplicationSupportPath() async {
    asked++;
    return path;
  }
}

void main() {
  late Directory folder;
  late _Folders folders;
  final original = PathProviderPlatform.instance;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('iam_default_store_');
    PathProviderPlatform.instance = folders = _Folders(folder.path);
  });
  tearDown(() async {
    IamService.instance?.dispose();
    await Hive.close();
    PathProviderPlatform.instance = original;
    folder.deleteSync(recursive: true);
  });

  const once = {'dismissBehavior': 'do_not_show_again'};

  /// The file work of Hive needs real time, more on a busy computer.
  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Triggers a launch and waits until it is handled or shows a message.
  Future<void> launch(WidgetTester tester) async {
    var handled = false;
    await tester.runAsync(
      () async => unawaited(
        IamService.instance!.onAppLaunch().then((_) => handled = true),
      ),
    );
    await waitFor(
      tester,
      () => handled || find.byType(Dialog).evaluate().isNotEmpty,
    );
  }

  Future<void> tapAndWait(WidgetTester tester, Host host, Finder button) async {
    final before = host.events.length;
    await tester.tap(button);
    await tester.pumpAndSettle();
    await waitFor(tester, () => host.events.length > before);
  }

  /// Everything in memory is gone. Only files stay.
  Future<void> restart(WidgetTester tester, Host host) async {
    IamService.instance!.dispose();
    await tester.runAsync(Hive.close);
    await pumpApp(tester, host);
    IamService.init(host);
  }

  for (final (name, button) in [
    ('dismissed', find.byTooltip('Close')),
    ('tapped', find.text('Go')),
  ]) {
    testWidgets('a $name message stays away after a restart', (tester) async {
      final host = Host([message('m', frequency: once, link: '/details')]);
      await pumpApp(tester, host);
      IamService.init(host);
      await launch(tester);
      expect(find.byType(Dialog), findsOneWidget);
      await tapAndWait(tester, host, button);

      await restart(tester, host);
      await launch(tester);

      expect(find.byType(Dialog), findsNothing);
      expect(host.errors, isEmpty);
    });
  }

  testWidgets('maxImpressions counts across restarts', (tester) async {
    final host = Host([
      message(
        'm',
        frequency: {'maxImpressions': 1, 'dismissBehavior': 'allow_retry'},
      ),
    ]);
    await pumpApp(tester, host);
    IamService.init(host);
    await launch(tester);
    await tapAndWait(tester, host, find.byTooltip('Close'));

    await restart(tester, host);
    await launch(tester);

    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('resetState before the first trigger clears what was saved', (
    tester,
  ) async {
    final host = Host([message('m', frequency: once)]);
    await pumpApp(tester, host);
    IamService.init(host);
    await launch(tester);
    await tapAndWait(tester, host, find.byTooltip('Close'));

    await restart(tester, host);
    await tester.runAsync(IamService.instance!.resetState);
    await launch(tester);

    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('a dismissal is kept when the app calls Hive.close()', (
    tester,
  ) async {
    final host = Host([message('m', frequency: once)]);
    await pumpApp(tester, host);
    IamService.init(host);
    await launch(tester);
    await tapAndWait(tester, host, find.byTooltip('Close'));

    await tester.runAsync(Hive.close);
    await launch(tester);

    expect(find.byType(Dialog), findsNothing);
    expect(host.errors, isEmpty);
  });

  testWidgets('does not touch the Hive folder of the app', (tester) async {
    final own = Directory('${folder.path}/own')..createSync();
    Hive.init(own.path);
    final host = Host([message('m')]);
    await pumpApp(tester, host);
    IamService.init(host);

    await launch(tester);

    expect(own.listSync(), isEmpty);
    expect(File('${folder.path}/iam_state.hive').existsSync(), isTrue);
  });

  testWidgets('without a folder, messages show and dismissals last until the '
      'restart', (tester) async {
    PathProviderPlatform.instance = _Folders(null);
    final host = Host([message('m', frequency: once)]);
    await pumpApp(tester, host);
    IamService.init(host);

    await launch(tester);
    expect(find.byType(Dialog), findsOneWidget);
    await tapAndWait(tester, host, find.byTooltip('Close'));
    await launch(tester);

    expect(find.byType(Dialog), findsNothing);
    expect(host.errors, hasLength(1));
  });

  testWidgets('a store of the app is used instead', (tester) async {
    final store = InMemoryIamStateStore();
    final host = Host([message('m', frequency: once)]);
    await pumpApp(tester, host);
    IamService.init(host, store: store);

    await launch(tester);

    expect(store.read('m')!.impressions, 1);
    expect(folders.asked, 0);
  });
}
