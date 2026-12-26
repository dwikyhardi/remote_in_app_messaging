import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';

class _Store extends InMemoryIamStateStore {
  /// Runs before each change and can hold it back or make it fail.
  Future<void> Function(IamMessageState next)? onChange;

  @override
  Future<IamMessageState> mutate(
    String messageId,
    IamMessageState Function(IamMessageState current) update,
  ) async {
    await onChange?.call(update(read(messageId) ?? const IamMessageState()));
    return super.mutate(messageId, update);
  }
}

/// Reports each page that opens, and nothing when one closes.
class _PushObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = route.settings.name;
    if (name != null) unawaited(IamService.instance?.onRoute(name));
  }
}

void main() {
  late _Store store;

  IamService start(Host host) => IamService.init(host, store: store = _Store());

  tearDown(() => IamService.instance?.dispose());

  const later = {'type': 'on_launch', 'delayMs': 1000};

  Future<void> passDelay(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  group('dispose', () {
    testWidgets('stops a message that waits for its delay', (tester) async {
      final host = Host([message('m', trigger: later)]);
      await pumpApp(tester, host);
      final service = start(host);
      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(milliseconds: 100));

      service.dispose();
      await passDelay(tester);

      expect(find.byType(Dialog), findsNothing);
      expect(store.read('m')?.impressions ?? 0, 0);
    });

    testWidgets('stops a message whose list is still loading', (tester) async {
      final loading = Completer<String>();
      final host = Host([message('m')])..onLoad = () => loading.future;
      await pumpApp(tester, host);
      final service = start(host);
      unawaited(service.onAppLaunch());

      service.dispose();
      loading.complete(host.payload);
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('init again shows a waiting message once', (tester) async {
      final host = Host([message('m', trigger: later)]);
      await pumpApp(tester, host);
      unawaited(start(host).onAppLaunch());
      await tester.pump(const Duration(milliseconds: 100));

      unawaited(start(host).onAppLaunch());
      await passDelay(tester);

      expect(find.byType(Dialog), findsOneWidget);
      expect(host.events, ['iam_message_shown']);
    });

    testWidgets('init again does not put a message on top of the open one', (
      tester,
    ) async {
      final host = Host([message('m')]);
      await pumpApp(tester, host);
      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();

      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
    });
  });

  group('during delayMs', () {
    final onDetails = message(
      'm',
      trigger: {...onRoute('/details'), 'delayMs': 1000},
    );

    Future<Host> openDetails(WidgetTester tester) async {
      final host = Host([onDetails]);
      await pumpApp(tester, host, observers: [_PushObserver()]);
      start(host);
      host.navigator.pushNamed('/details');
      await tester.pump(const Duration(milliseconds: 100));
      return host;
    }

    testWidgets('the message shows when the user stays', (tester) async {
      await openDetails(tester);
      await passDelay(tester);
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('a user who goes back does not get it', (tester) async {
      final host = await openDetails(tester);
      host.navigator.pop();
      await passDelay(tester);
      expect(find.byType(Dialog), findsNothing);
      expect(store.read('m')?.impressions ?? 0, 0);
    });

    testWidgets('a user who goes on does not get it', (tester) async {
      final host = await openDetails(tester);
      host.navigator.pushNamed('/login');
      await passDelay(tester);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('a user who goes on and comes back gets it', (tester) async {
      final host = await openDetails(tester);
      host.navigator.pushNamed('/login');
      await tester.pump(const Duration(milliseconds: 100));
      host.navigator.pop();
      await passDelay(tester);
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('a user who goes back and opens the page again gets it', (
      tester,
    ) async {
      final host = await openDetails(tester);
      host.navigator.pop();
      await tester.pump(const Duration(milliseconds: 100));
      host.navigator.pushNamed('/details');
      await passDelay(tester);
      expect(find.byType(Dialog), findsOneWidget);
    });

    for (final delayMs in [0, 1000]) {
      testWidgets('a user who goes back while the list loads does not get it, '
          'delayMs $delayMs', (tester) async {
        final loading = Completer<String>();
        final host = Host([
          message('m', trigger: {...onRoute('/details'), 'delayMs': delayMs}),
        ])..onLoad = () => loading.future;
        await pumpApp(tester, host, observers: [_PushObserver()]);
        start(host);
        host.navigator.pushNamed('/details');
        await tester.pumpAndSettle();
        host.navigator.pop();
        await tester.pumpAndSettle();
        loading.complete(host.payload);
        await passDelay(tester);
        expect(find.byType(Dialog), findsNothing);
      });
    }

    testWidgets('a user who logs in sees the variant that is kept', (
      tester,
    ) async {
      final host = Host([
        {
          ...message('m', trigger: later),
          'variants': [
            for (final title in ['A', 'B'])
              {
                'content': {'title': title},
              },
          ],
        },
      ]);
      for (final user in ['u1', 'u2', 'u3', 'u4']) {
        host.userId = '';
        await pumpApp(tester, host);
        unawaited(start(host).onAppLaunch());
        await tester.pump(const Duration(milliseconds: 100));
        host.userId = user;
        await passDelay(tester);
        final kept = store.read('m')!.stickyVariantIndex!;
        expect(find.text('AB'[kept]), findsOneWidget, reason: user);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a dialog without a name does not count as leaving', (
      tester,
    ) async {
      final host = await openDetails(tester);
      showDialog<void>(
        context: host.navigatorKey.currentContext!,
        builder: (_) => const Text('own dialog'),
      );
      await passDelay(tester);
      expect(find.text('m'), findsOneWidget);
    });

    testWidgets('names the navigator does not know still work', (tester) async {
      final host = Host([
        message('m', trigger: {...onRoute('/tab/2'), 'delayMs': 1000}),
      ]);
      await pumpApp(tester, host);
      unawaited(start(host).onRoute('/tab/2'));
      await passDelay(tester);
      expect(find.byType(Dialog), findsOneWidget);
    });

    for (final (name, change) in [
      ('kill switch', (Host host) => host.enabled = false),
      ('another user', (Host host) => host.userId = 'u2'),
    ]) {
      testWidgets('$name stops the message', (tester) async {
        final host = Host([
          {
            ...message('m', trigger: later),
            'targeting': {
              'allowUserIds': ['u1'],
            },
          },
        ]);
        await pumpApp(tester, host);
        unawaited(start(host).onAppLaunch());
        await tester.pump(const Duration(milliseconds: 100));
        change(host);
        await passDelay(tester);
        expect(find.byType(Dialog), findsNothing);
      });
    }
  });

  for (final (name, link, tap) in [
    ('dismissed', null, find.byTooltip('Close')),
    ('tapped', '/details', find.text('Go')),
  ]) {
    testWidgets('resetState also forgets a message that is $name afterwards', (
      tester,
    ) async {
      final host = Host([
        message(
          'm',
          link: link,
          frequency: {'dismissBehavior': 'do_not_show_again'},
        ),
      ]);
      await pumpApp(tester, host);
      final service = start(host);
      unawaited(service.onAppLaunch());
      await tester.pumpAndSettle();

      await service.resetState();
      await tester.tap(tap);
      await tester.pumpAndSettle();

      expect(store.read('m'), isNull);
    });
  }

  testWidgets('resetState after init again also covers the open message', (
    tester,
  ) async {
    final host = Host([
      message('m', frequency: {'dismissBehavior': 'do_not_show_again'}),
    ]);
    await pumpApp(tester, host);
    unawaited(start(host).onAppLaunch());
    await tester.pumpAndSettle();

    await IamService.init(host, store: store).resetState();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(store.read('m'), isNull);
  });

  testWidgets('a message whose navigator goes away before it shows is not '
      'counted', (tester) async {
    final host = Host([message('m')]);
    await pumpApp(tester, host);
    final service = start(host);
    final saving = Completer<void>();
    store.onChange = (next) async {
      if (next.impressions == 1) await saving.future;
    };
    unawaited(service.onAppLaunch());
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    saving.complete();
    await tester.pumpAndSettle();

    expect(host.events, isEmpty);
    expect(store.read('m')!.impressions, 0);
  });

  group('a host that throws', () {
    testWidgets('in isEnabled is logged', (tester) async {
      final host = _BrokenSwitchHost();
      await start(host).onAppLaunch();
      expect(host.errors, hasLength(1));
    });

    testWidgets('in trackEvent still shows the message and opens the link', (
      tester,
    ) async {
      final host = Host([message('m', link: '/details')])
        ..onTrack = (_) => throw StateError('tracking is down');
      await pumpApp(tester, host);
      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();

      expect(host.links, ['/details']);
      expect(host.errors, hasLength(2));
    });

    testWidgets('while it saves the tap still opens the link', (tester) async {
      final host = Host([message('m', link: '/details')]);
      await pumpApp(tester, host);
      final service = start(host);
      store.onChange = (next) async {
        if (next.ctaClicked) throw StateError('disk is full');
      };
      unawaited(service.onAppLaunch());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();

      expect(host.links, ['/details']);
      expect(host.errors, hasLength(1));
    });

    testWidgets('in openDeepLink sends iam_cta_invalid_path', (tester) async {
      final host = Host([message('m', link: '/unknown')])
        ..onDeepLink = (_) => throw StateError('no such page');
      await pumpApp(tester, host);
      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();

      expect(host.events.last, 'iam_cta_invalid_path');
      expect(host.errors, hasLength(1));
    });
  });
}

class _BrokenSwitchHost extends Host {
  _BrokenSwitchHost() : super([]);

  @override
  bool isEnabled() => throw StateError('no config yet');
}
