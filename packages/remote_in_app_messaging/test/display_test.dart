import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';
import 'support/images.dart';

void main() {
  late InMemoryIamStateStore store;

  IamService start(Host host) =>
      IamService.init(host, store: store = InMemoryIamStateStore());

  tearDown(() => IamService.instance?.dispose());

  group('one message at a time', () {
    final both = [
      message('for event', trigger: onEvent('card')),
      message('for route', trigger: onRoute('/details')),
    ];

    for (final warm in [false, true]) {
      testWidgets('two triggers in one tick show one message, '
          '${warm ? 'loaded before' : 'first load'}', (tester) async {
        final host = Host(both);
        await pumpApp(tester, host);
        final service = start(host);
        if (warm) await service.onEvent('other');

        unawaited(service.onEvent('card'));
        unawaited(service.onRoute('/details'));
        await tester.pumpAndSettle();

        expect(find.byType(Dialog), findsOneWidget);
        expect(host.events, ['iam_message_shown']);
      });
    }

    testWidgets('a trigger without a message does not cost the other one '
        'its turn', (tester) async {
      final host = Host(both);
      await pumpApp(tester, host);
      final service = start(host);

      unawaited(service.onEvent('other'));
      unawaited(service.onRoute('/details'));
      await tester.pumpAndSettle();

      expect(find.text('for route'), findsOneWidget);
    });

    testWidgets('the same trigger twice stays within maxImpressions', (
      tester,
    ) async {
      final host = Host([
        message('once', frequency: {'maxImpressions': 1}),
      ]);
      await pumpApp(tester, host);
      final service = start(host);

      unawaited(service.onAppLaunch());
      unawaited(service.onAppLaunch());
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(store.read('once')!.impressions, 1);
    });

    testWidgets('two triggers waiting for the same delay stay within '
        'maxImpressions', (tester) async {
      final host = Host([
        message(
          'once',
          trigger: {'type': 'on_launch', 'delayMs': 1000},
          frequency: {'maxImpressions': 1, 'dismissBehavior': 'allow_retry'},
        ),
      ]);
      await pumpApp(tester, host);
      final service = start(host);

      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(milliseconds: 500));
      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(store.read('once')!.impressions, 1);
    });

    testWidgets('a trigger during the delay does not bring the message back', (
      tester,
    ) async {
      final host = Host([
        message(
          'm',
          trigger: {'type': 'on_launch', 'delayMs': 1000},
          link: '/details',
        ),
      ]);
      await pumpApp(tester, host);
      final service = start(host);

      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(milliseconds: 500));
      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      await tester.tap(find.text('Go'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(host.events, ['iam_message_shown', 'iam_cta_clicked']);

      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('a message waiting for its delay does not hold back others', (
      tester,
    ) async {
      final host = Host([
        message('late', trigger: {'type': 'on_launch', 'delayMs': 30000}),
        message('now', trigger: onEvent('card')),
      ]);
      await pumpApp(tester, host);
      final service = start(host);

      unawaited(service.onAppLaunch());
      await tester.pump(const Duration(seconds: 1));
      unawaited(service.onEvent('card'));
      await tester.pumpAndSettle();
      expect(find.text('now'), findsOneWidget);

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('late'), findsNothing);
      expect(find.text('now'), findsOneWidget);
    });
  });

  group('host code cannot block later messages', () {
    List<Map<String, Object?>> messages() => [
      message('launch', link: '/details'),
      message('for route', trigger: onRoute('/details')),
      message('for event', trigger: onEvent('card')),
    ];

    Future<void> tapGo(WidgetTester tester, Host host) async {
      await pumpApp(tester, host, observers: [_RouteTriggers()]);
      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
    }

    testWidgets('openDeepLink that waits for the page it opens', (
      tester,
    ) async {
      final host = Host(messages());
      host.onDeepLink = (url) async {
        await host.navigator.pushNamed(url);
        return true;
      };
      await tapGo(tester, host);

      expect(find.text('page /details'), findsOneWidget);
      expect(find.text('for route'), findsOneWidget);
    });

    testWidgets('openDeepLink that never completes', (tester) async {
      final host = Host(messages())
        ..onDeepLink = (_) => Completer<bool>().future;
      await tapGo(tester, host);

      unawaited(IamService.instance!.onEvent('card'));
      await tester.pumpAndSettle();

      expect(find.text('for event'), findsOneWidget);
    });

    testWidgets('openDeepLink that ends late does not free the place of the '
        'message on screen', (tester) async {
      final opened = Completer<bool>();
      final host = Host(messages())..onDeepLink = (_) => opened.future;
      await tapGo(tester, host);
      final service = IamService.instance!;
      unawaited(service.onEvent('card'));
      await tester.pumpAndSettle();

      opened.complete(true);
      await tester.pumpAndSettle();
      unawaited(service.onRoute('/details'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('for event'), findsOneWidget);
    });

    testWidgets('openDeepLink that throws', (tester) async {
      final host = Host(messages())
        ..onDeepLink = (_) => throw StateError('no such page');
      await tapGo(tester, host);

      unawaited(IamService.instance!.onEvent('card'));
      await tester.pumpAndSettle();

      expect(find.text('for event'), findsOneWidget);
      expect(host.errors, hasLength(1));
    });

    testWidgets('trackEvent that throws', (tester) async {
      final host = Host(messages())
        ..onTrack = (_) => throw StateError('analytics is down');
      await pumpApp(tester, host);
      final service = start(host);
      unawaited(service.onAppLaunch());
      await tester.pumpAndSettle();
      host.navigator.pop();
      await tester.pumpAndSettle();

      unawaited(service.onEvent('card'));
      await tester.pumpAndSettle();

      expect(find.text('for event'), findsOneWidget);
    });

    testWidgets('loadMessagesJson that never completes, once the cache is '
        'cleared', (tester) async {
      final host = Host(messages())..onLoad = () => Completer<String>().future;
      await pumpApp(tester, host);
      final service = start(host);
      unawaited(service.onAppLaunch());
      await tester.pump();

      host.onLoad = null;
      service.invalidateCache();
      unawaited(service.onEvent('card'));
      await tester.pumpAndSettle();

      expect(find.text('for event'), findsOneWidget);
    });

    testWidgets('a navigator that goes away with the message', (tester) async {
      final host = Host(messages());
      await pumpApp(tester, host);
      final service = start(host);
      unawaited(service.onAppLaunch());
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await pumpApp(tester, host);
      unawaited(service.onAppLaunch());
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
    });
  });

  testWidgets('a dialog stays the only one when the nested navigator of the '
      'app goes away', (tester) async {
    final host = Host([message('m')]);
    Future<void> pump({required bool loading}) => tester.pumpWidget(
      MaterialApp(
        home: loading
            ? const SizedBox()
            : Navigator(
                key: host.navigatorKey,
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => const Scaffold()),
              ),
      ),
    );
    await pump(loading: false);
    final service = start(host);
    unawaited(service.onAppLaunch());
    await tester.pumpAndSettle();

    await pump(loading: true);
    await pump(loading: false);
    unawaited(service.onAppLaunch());
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
  });

  group('only the user dismisses a message', () {
    const layouts = ['modal', 'bottom_sheet', 'fullscreen', 'image_only_modal'];

    const imageUrl = 'https://example.com/a.png';

    Future<Host> show(WidgetTester tester, String layout) async {
      await cacheImage(tester, imageUrl);
      final host = Host([
        message(
          'm',
          layout: layout,
          frequency: const {},
          content: {
            if (layout == 'image_only_modal') 'imageUrl': imageUrl,
          },
        ),
      ]);
      await pumpApp(tester, host);
      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close), findsOneWidget);
      return host;
    }

    final moves = <String, void Function(NavigatorState)>{
      'pushNamedAndRemoveUntil': (navigator) =>
          navigator.pushNamedAndRemoveUntil('/login', (_) => false),
      'popUntil': (navigator) => navigator.popUntil((route) => route.isFirst),
      'pushReplacementNamed': (navigator) =>
          navigator.pushReplacementNamed('/login'),
      'pop': (navigator) => navigator.pop(),
    };
    for (final MapEntry(key: name, value: move) in moves.entries) {
      for (final layout in layouts) {
        testWidgets('$name under $layout is not a dismiss', (tester) async {
          final host = await show(tester, layout);
          move(host.navigator);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.close), findsNothing);
          expect(host.events, ['iam_message_shown']);
          expect(store.read('m')!.dismissed, false);

          unawaited(IamService.instance!.onAppLaunch());
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.close), findsOneWidget);
        });
      }
    }

    testWidgets('a router that replaces the page is not a dismiss', (
      tester,
    ) async {
      final host = Host([message('m', frequency: const {})]);
      final router = _Pages(host.navigatorKey);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: router));
      unawaited(start(host).onAppLaunch());
      await tester.pumpAndSettle();
      expect(find.text('m'), findsOneWidget);

      router.go('home');
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
      expect(find.text('m'), findsNothing);
      expect(host.events, ['iam_message_shown']);
      expect(store.read('m')!.dismissed, false);
    });

    final userActions =
        <String, (List<String>, Future<void> Function(WidgetTester))>{
          'the close button': (
            layouts,
            (tester) => tester.tap(find.byIcon(Icons.close)),
          ),
          'a tap outside': (
            ['modal', 'bottom_sheet', 'image_only_modal'],
            (tester) => tester.tapAt(const Offset(5, 5)),
          ),
          'back': (
            layouts,
            (tester) => tester.binding.handlePopRoute(),
          ),
          'a fling': (
            ['bottom_sheet'],
            (tester) =>
                tester.fling(find.text('m'), const Offset(0, 200), 2000),
          ),
          'a slow drag to the bottom': (
            ['bottom_sheet'],
            (tester) => tester.timedDrag(
              find.text('m'),
              const Offset(0, 500),
              const Duration(seconds: 2),
            ),
          ),
          'a screen reader on the drag handle': (
            ['bottom_sheet'],
            (tester) async {
              final semantics = tester.ensureSemantics();
              await tester.pump();
              tester.semantics.tap(find.semantics.byLabel('Dismiss').last);
              semantics.dispose();
            },
          ),
        };
    for (final MapEntry(key: name, value: (on, act)) in userActions.entries) {
      for (final layout in on) {
        testWidgets('$name on $layout is a dismiss', (tester) async {
          final host = await show(tester, layout);
          await act(tester);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.close), findsNothing);
          expect(host.events, ['iam_message_shown', 'iam_dismissed']);
          expect(store.read('m')!.dismissed, true);
        });
      }
    }

    testWidgets('a sheet dragged halfway and let go stays open', (
      tester,
    ) async {
      final host = await show(tester, 'bottom_sheet');
      await tester.timedDrag(
        find.text('m'),
        const Offset(0, 20),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close), findsOneWidget);

      host.navigator.pop();
      await tester.pumpAndSettle();
      expect(store.read('m')!.dismissed, false);
    });
  });
}

/// Fires a route trigger for each page, as the quick start shows.
class _RouteTriggers extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name case final name?) {
      unawaited(IamService.instance?.onRoute(name));
    }
  }
}

/// The page list of a router package, such as go_router or auto_route.
class _Pages extends RouterDelegate<Object> with ChangeNotifier {
  _Pages(this._key);

  final GlobalKey<NavigatorState> _key;
  String _page = 'splash';

  void go(String page) {
    _page = page;
    notifyListeners();
  }

  @override
  Widget build(BuildContext context) => Navigator(
    key: _key,
    onDidRemovePage: (_) {},
    pages: [
      MaterialPage<void>(
        key: ValueKey(_page),
        child: Scaffold(body: Text(_page)),
      ),
    ],
  );

  @override
  Future<bool> popRoute() async => false;

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}
