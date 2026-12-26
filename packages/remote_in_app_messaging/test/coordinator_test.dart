import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

class _FakeBindings implements IamHostBindings {
  _FakeBindings({required this.json, this.enabled = true});

  final String json;
  final bool enabled;

  final List<MapEntry<String, Map<String, dynamic>>> trackedEvents =
      <MapEntry<String, Map<String, dynamic>>>[];
  final List<String> deepLinks = <String>[];
  final List<String> externalUrls = <String>[];
  bool deepLinkResult = true;
  bool externalUrlResult = true;

  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  List<String> get eventNames => [for (final e in trackedEvents) e.key];

  @override
  IamUserContext currentUser() => const IamUserContext(
    userId: 'u1',
    platform: 'android',
    env: 'production',
    appVersion: '1.0.0',
  );

  @override
  bool isEnabled() => enabled;

  @override
  Future<String> loadMessagesJson() async => json;

  @override
  void logError(Object error, [StackTrace? stackTrace, String? context]) {}

  @override
  void logInfo(String message, {Map<String, Object?>? data}) {}

  @override
  Future<bool> openDeepLink(String url) async {
    deepLinks.add(url);
    return deepLinkResult;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    externalUrls.add(url);
    return externalUrlResult;
  }

  @override
  void trackEvent(String name, Map<String, dynamic> params) {
    trackedEvents.add(MapEntry<String, Map<String, dynamic>>(name, params));
  }
}

class _RecordingRenderer implements IamRenderer {
  _RecordingRenderer(this.result);

  final IamRenderResult result;
  int calls = 0;

  @override
  Future<IamRenderResult> show({
    required BuildContext context,
    required IamContent content,
    bool showCloseButton = true,
  }) async {
    calls += 1;
    return result;
  }
}

const String _jsonOneMessage = '''
{
  "messages": [
    {
      "id": "m1",
      "layout": "modal",
      "trigger": {"type": "on_launch"},
      "variants": [
        {
          "weight": 1,
          "content": {
            "title": "Hi",
            "body":  "Welcome"
          }
        }
      ]
    }
  ]
}
''';

Future<InAppMessagingCoordinator> _arrange(
  WidgetTester tester,
  _FakeBindings bindings,
  _RecordingRenderer renderer, {
  IamStateStore? store,
}) async {
  await _mountNavigator(tester, bindings.navigatorKey);
  final s = store ?? InMemoryIamStateStore();
  return InAppMessagingCoordinator(
    bindings: bindings,
    engine: InAppMessagingEngine(stateStore: s),
    store: s,
    renderers: <IamLayout, IamRenderer>{IamLayout.modal: renderer},
  );
}

Future<void> _mountNavigator(
  WidgetTester tester,
  GlobalKey<NavigatorState> key,
) async {
  await tester.pumpWidget(
    WidgetsApp(
      navigatorKey: key,
      color: const Color(0xFF000000),
      onGenerateRoute: (_) => PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'onTrigger → render → impression + shown analytics + deep link CTA',
    (WidgetTester tester) async {
      final bindings = _FakeBindings(json: _jsonOneMessage);

      const primary = IamCta(
        label: 'Go',
        action: IamActionType.deepLink,
        url: '/home',
      );
      final renderer = _RecordingRenderer(const IamRenderResult.cta(primary));
      final IamStateStore store = InMemoryIamStateStore();
      final coord = await _arrange(tester, bindings, renderer, store: store);

      await coord.onTrigger(const IamTriggerContext.launch());

      expect(renderer.calls, 1);
      expect(bindings.deepLinks, <String>['/home']);

      expect(bindings.eventNames, <String>[
        'iam_message_shown',
        'iam_cta_clicked',
      ]);

      final state = store.read('m1');
      expect(state!.impressions, 1);
      expect(state.ctaClicked, true);
      expect(state.stickyVariantIndex, 0);
    },
  );

  testWidgets('dismiss records dismissed flag + iam_dismissed event', (
    WidgetTester tester,
  ) async {
    final bindings = _FakeBindings(json: _jsonOneMessage);

    final renderer = _RecordingRenderer(const IamRenderResult.dismissed());
    final IamStateStore store = InMemoryIamStateStore();
    final coord = await _arrange(tester, bindings, renderer, store: store);

    await coord.onTrigger(const IamTriggerContext.launch());

    expect(store.read('m1')!.dismissed, true);
    expect(bindings.eventNames, <String>['iam_message_shown', 'iam_dismissed']);
  });

  testWidgets('no-op when globally disabled', (WidgetTester tester) async {
    final bindings = _FakeBindings(json: _jsonOneMessage, enabled: false);

    final renderer = _RecordingRenderer(const IamRenderResult.dismissed());
    final coord = await _arrange(tester, bindings, renderer);

    await coord.onTrigger(const IamTriggerContext.launch());

    expect(renderer.calls, 0);
    expect(bindings.trackedEvents, isEmpty);
  });

  testWidgets('invalid deep link path tracks iam_cta_invalid_path', (
    WidgetTester tester,
  ) async {
    final bindings = _FakeBindings(json: _jsonOneMessage)
      ..deepLinkResult = false;

    final renderer = _RecordingRenderer(
      const IamRenderResult.cta(
        IamCta(label: 'Go', action: IamActionType.deepLink, url: '/bad'),
      ),
    );
    final coord = await _arrange(tester, bindings, renderer);

    await coord.onTrigger(const IamTriggerContext.launch());

    expect(bindings.eventNames, contains('iam_cta_invalid_path'));
  });

  testWidgets('null/empty deepLink url emits iam_cta_invalid_path', (
    WidgetTester tester,
  ) async {
    final bindings = _FakeBindings(json: _jsonOneMessage);

    final renderer = _RecordingRenderer(
      const IamRenderResult.cta(
        IamCta(label: 'Go', action: IamActionType.deepLink, url: ''),
      ),
    );
    final coord = await _arrange(tester, bindings, renderer);

    await coord.onTrigger(const IamTriggerContext.launch());

    expect(bindings.deepLinks, isEmpty);
    expect(bindings.eventNames, contains('iam_cta_invalid_path'));
  });

  testWidgets('null/empty externalUrl emits iam_cta_invalid_path', (
    WidgetTester tester,
  ) async {
    final bindings = _FakeBindings(json: _jsonOneMessage);

    final renderer = _RecordingRenderer(
      const IamRenderResult.cta(
        IamCta(label: 'Go', action: IamActionType.externalUrl),
      ),
    );
    final coord = await _arrange(tester, bindings, renderer);

    await coord.onTrigger(const IamTriggerContext.launch());

    expect(bindings.externalUrls, isEmpty);
    expect(bindings.eventNames, contains('iam_cta_invalid_path'));
  });

  testWidgets('failed external URL emits iam_cta_invalid_path', (
    WidgetTester tester,
  ) async {
    final bindings = _FakeBindings(json: _jsonOneMessage)
      ..externalUrlResult = false;

    final renderer = _RecordingRenderer(
      const IamRenderResult.cta(
        IamCta(
          label: 'Open',
          action: IamActionType.externalUrl,
          url: 'https://example.com',
        ),
      ),
    );
    final coord = await _arrange(tester, bindings, renderer);

    await coord.onTrigger(const IamTriggerContext.launch());

    expect(bindings.externalUrls, <String>['https://example.com']);
    expect(bindings.eventNames, contains('iam_cta_invalid_path'));
  });

  testWidgets(
    'concurrent onTrigger calls invoke loadMessagesJson at most once',
    (WidgetTester tester) async {
      final bindings = _CountingBindings(json: _jsonOneMessage);

      final renderer = _RecordingRenderer(const IamRenderResult.dismissed());
      final coord = await _arrange(tester, bindings, renderer);

      // Hold the host's `loadMessagesJson` open until both triggers have been
      // queued so the second call must hit the in-flight de-dup path inside
      // [IamMessageRepository] instead of getting a freshly-cached value.
      final f1 = coord.onTrigger(const IamTriggerContext.launch());
      final f2 = coord.onTrigger(const IamTriggerContext.launch());
      bindings.release();
      await Future.wait<void>(<Future<void>>[f1, f2]);

      expect(bindings.loadCalls, 1);
    },
  );
}

class _CountingBindings extends _FakeBindings {
  _CountingBindings({required super.json});

  int loadCalls = 0;
  final Completer<void> _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Future<String> loadMessagesJson() async {
    loadCalls += 1;
    await _gate.future;
    return json;
  }
}
