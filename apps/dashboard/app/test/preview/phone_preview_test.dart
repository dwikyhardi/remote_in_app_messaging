import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/preview/phone_panel.dart';
import 'package:iam_dashboard_app/preview/phone_preview.dart';
import 'package:iam_dashboard_app/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

Map<String, dynamic> message({
  String layout = 'modal',
  Map<String, dynamic> content = const {},
  List<Map<String, dynamic>>? variants,
}) => {
  'id': 'm',
  'layout': layout,
  'variants':
      variants ??
      [
        {
          'content': {
            'title': 'Hello',
            'body': 'World',
            'primaryCta': {
              'label': 'Open',
              'action': 'deep_link',
              'url': '/card',
            },
            'secondaryCta': {'label': 'Later', 'action': 'close'},
            ...content,
          },
        },
      ],
};

Finder marked(String identifier) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.identifier == identifier,
);

void main() {
  late PreviewController preview;
  late GlobalKey<NavigatorState> dashboard;

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
    Widget? page,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    preview = PreviewController();
    addTearDown(preview.dispose);
    dashboard = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: dashboard,
        theme: dashboardTheme(Brightness.light),
        builder: (context, child) =>
            PreviewHost(controller: preview, child: child!),
        home: page ?? const Scaffold(body: TextField(key: Key('form'))),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(
    WidgetTester tester,
    Map<String, dynamic> raw, {
    int variant = 0,
  }) async {
    preview.show(raw, variant: variant);
    await settle(tester);
  }

  /// Pictures load in real time, not in the test's own time.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(finder, findsOneWidget);
  }

  void expectInPhone(Finder finder, Matcher matcher) {
    expect(
      find.descendant(of: find.byType(PhonePanel), matching: finder),
      matcher,
    );
    expect(
      find.descendant(of: find.byKey(dashboard), matching: finder),
      findsNothing,
    );
  }

  for (final (layout, frame) in [
    ('modal', Dialog),
    ('bottom_sheet', BottomSheet),
    ('fullscreen', IamBody),
  ]) {
    testWidgets('draws $layout inside the phone only', (tester) async {
      await start(tester);
      await show(tester, message(layout: layout));
      expectInPhone(find.byType(frame), findsOneWidget);
      for (final id in [
        'iam-title',
        'iam-body-content',
        'iam-primary-cta',
        'iam-secondary-cta',
        'iam-close-button',
      ]) {
        expectInPhone(marked(id), findsOneWidget);
      }
      expect(dashboard.currentState!.canPop(), isFalse);
    });
  }

  testWidgets('draws image_only_modal with a box for an app picture', (
    tester,
  ) async {
    await start(tester);
    await show(
      tester,
      message(
        layout: 'image_only_modal',
        content: {'imageUrl': 'assets/a.png'},
      ),
    );
    expectInPhone(find.byType(IamImage), findsOneWidget);
    expect(find.textContaining('file inside your app'), findsOneWidget);
    await waitFor(
      tester,
      find.byWidgetPredicate((w) => w is RawImage && w.image != null),
    );

    await show(
      tester,
      message(
        layout: 'image_only_modal',
        content: {'imageUrl': 'assets/<a>&.svg'},
      ),
    );
    await waitFor(
      tester,
      find.descendant(
        of: find.byType(IamImage),
        matching: find.byType(FittedBox),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('follows the variant', (tester) async {
    await start(tester);
    final raw = message(
      variants: [
        for (final title in ['First', 'Second'])
          {
            'content': {'title': title},
          },
      ],
    );
    await show(tester, raw);
    expectInPhone(find.text('First'), findsOneWidget);
    await show(tester, raw, variant: 1);
    expectInPhone(find.text('Second'), findsOneWidget);
    expect(find.text('First'), findsNothing);
    await show(tester, raw, variant: 7);
    expect(find.textContaining('no content yet'), findsOneWidget);
  });

  testWidgets('typing keeps the focus and never stacks messages', (
    tester,
  ) async {
    final field = TextEditingController();
    addTearDown(field.dispose);
    await start(
      tester,
      page: Scaffold(
        body: TextField(
          key: const Key('form'),
          controller: field,
          onChanged: (text) => preview.show(message(content: {'title': text})),
        ),
      ),
    );
    await show(tester, message());
    await tester.tap(find.byKey(const Key('form')));
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    for (final layout in ['modal', 'bottom_sheet', 'fullscreen']) {
      preview.show(message(layout: layout));
      await settle(tester);
      expect(FocusManager.instance.primaryFocus, focus);
    }
    for (final text in ['H', 'Hi', 'Hi t', 'Hi th', 'Hi there']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump();
      // Swapped at once: one message, no entrance animation.
      expectInPhone(find.byType(IamBody), findsOneWidget);
      final fade = ModalRoute.of(tester.element(find.byType(IamBody)));
      expect(fade!.animation!.value, 1);
      expect(FocusManager.instance.primaryFocus, focus);
    }
    expectInPhone(
      find.descendant(
        of: marked('iam-title'),
        matching: find.text('Hi there'),
      ),
      findsOneWidget,
    );
    expect(field.text, 'Hi there');
  });

  testWidgets('escape and back leave page and phone alone', (tester) async {
    await start(tester);
    dashboard.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: TextField(key: Key('second'))),
      ),
    );
    await show(tester, message());
    await tester.tap(find.byKey(const Key('second')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const Key('second')), findsOneWidget);
    expectInPhone(find.byType(IamBody), findsOneWidget);
    dashboard.currentState!.pop();
    await settle(tester);
    // Nothing left to go back to: the phone does not take the back gesture.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expectInPhone(find.byType(IamBody), findsOneWidget);
  });

  testWidgets('a tapped button opens nothing and the message returns', (
    tester,
  ) async {
    await start(tester);
    await show(tester, message());
    await tester.tap(marked('iam-primary-cta'));
    await settle(tester);
    expect(find.text('Would open: /card'), findsOneWidget);
    expectInPhone(find.byType(IamBody), findsOneWidget);
    await tester.tap(marked('iam-secondary-cta'));
    await settle(tester);
    expect(find.text('Would close the message.'), findsOneWidget);
    expectInPhone(find.byType(IamBody), findsOneWidget);
  });

  testWidgets('closing offers to show the message again', (tester) async {
    await start(tester);
    await show(tester, message());
    await tester.tap(marked('iam-close-button'));
    await settle(tester);
    expect(find.text('Closed'), findsOneWidget);
    expect(find.byType(IamBody), findsNothing);
    await tester.tap(find.text('Show again'));
    await settle(tester);
    expect(find.text('Closed'), findsNothing);
    expectInPhone(find.byType(IamBody), findsOneWidget);
  });

  testWidgets('says why instead of failing on a bad message', (tester) async {
    await start(tester);
    for (final (raw, words) in [
      ({...message(), 'layout': 'popup'}, 'The app would skip this message.'),
      ({...message(), 'variants': 3}, 'The app would skip this message.'),
      (<String, dynamic>{}, 'The app would skip this message.'),
      ({...message(), 'variants': <Object>[]}, 'no content yet'),
      (message(layout: 'image_only_modal'), 'no image is set'),
      (
        message(
          content: {
            'style': {
              'padding': {'all': -4},
            },
          },
        ),
        'size below 0',
      ),
      (
        message(
          content: {
            'style': {
              'titleStyle': {'fontSize': 1e9},
            },
          },
        ),
        'too large to draw',
      ),
    ]) {
      await show(tester, raw);
      expect(tester.takeException(), isNull);
      expect(find.textContaining(words), findsOneWidget, reason: words);
      expect(find.byType(IamBody), findsNothing);
      await show(tester, message());
      expectInPhone(find.byType(IamBody), findsOneWidget);
    }
  });

  testWidgets('a number in an unknown field does not matter', (tester) async {
    await start(tester);
    for (final content in [
      {'campaignId': 20261220},
      {
        'style': {
          'campaign': {'id': 20261220},
        },
      },
    ]) {
      await show(tester, message(content: content));
      expect(find.textContaining('too large'), findsNothing);
      expectInPhone(find.byType(IamBody), findsOneWidget);
      await show(tester, message());
      expectInPhone(find.byType(IamBody), findsOneWidget);
    }
  });

  testWidgets('recovers when Flutter fails to draw the message', (
    tester,
  ) async {
    for (final broken in [const _Throws(), const _HasNoSize()]) {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          builder: (context, _) => PhonePanel(
            message: message(),
            variant: 0,
            renderers: {.modal: _Renderer(broken)},
          ),
        ),
      );
      await settle(tester);
      expect(tester.takeException(), isNotNull);
      expect(find.textContaining('cannot be drawn'), findsOneWidget);
      expect(find.byWidget(broken), findsNothing);
      await settle(tester);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('explains a picture that does not load', (tester) async {
    await start(tester);
    for (final file in ['a.png', 'a.svg']) {
      await show(
        tester,
        message(content: {'imageUrl': 'https://example.com/$file'}),
      );
      await waitFor(tester, find.textContaining('could not load this picture'));
      await show(tester, message());
      expect(find.textContaining('could not load'), findsNothing);
    }
  });

  testWidgets('names a font that only the app has', (tester) async {
    await start(tester);
    await show(
      tester,
      message(
        content: {
          'style': {
            'titleStyle': {'fontFamily': 'Fancy'},
          },
        },
      ),
    );
    expect(find.textContaining('The font "Fancy"'), findsOneWidget);
  });

  testWidgets('switches size and brightness', (tester) async {
    await start(tester);
    await show(tester, message());
    BuildContext inPhone() => tester.element(find.byType(IamBody));
    expect(MediaQuery.sizeOf(inPhone()), const Size(390, 844));
    expect(Theme.of(inPhone()).brightness, Brightness.light);
    await tester.tap(find.text('Small phone'));
    await tester.tap(find.text('Dark mode'));
    await settle(tester);
    expect(MediaQuery.sizeOf(inPhone()), const Size(360, 640));
    expect(Theme.of(inPhone()).brightness, Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow screen opens the phone over the page', (tester) async {
    await start(tester, size: const Size(360, 640), textScale: 2);
    await tester.enterText(find.byKey(const Key('form')), 'kept');
    expect(find.text('Show preview'), findsNothing);
    await show(tester, message());
    expect(find.byType(PhonePanel), findsNothing);
    await tester.tap(find.text('Show preview'));
    await settle(tester);
    expectInPhone(find.byType(IamBody), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(PhonePanel), findsNothing);
    expect(find.text('kept'), findsOneWidget);
    preview.hide();
    await settle(tester);
    expect(find.text('Show preview'), findsNothing);
  });

  testWidgets('Tab goes from the page to the phone controls and back', (
    tester,
  ) async {
    // Browsers leave the page after the last field; tests do not by default.
    await start(
      tester,
      page: Navigator(
        routeTraversalEdgeBehavior: TraversalEdgeBehavior.leaveFlutterView,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: TextField(key: Key('form'))),
        ),
      ),
    );
    await show(tester, message());
    await tester.tap(find.byKey(const Key('form')));
    await tester.pump();
    final field = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(tester);
    BuildContext focused() => FocusManager.instance.primaryFocus!.context!;
    expect(
      focused().findAncestorWidgetOfExactType<FilterChip>(),
      isNotNull,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    expect(FocusManager.instance.primaryFocus, field);
  });

  testWidgets('the page stays readable for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(
      tester,
      page: const Scaffold(body: Text('Form text')),
    );
    await show(tester, message());
    expect(find.semantics.byLabel('Form text'), findsOne);
    expect(
      find.semantics.byLabel('Picture of the message on a phone'),
      findsOne,
    );
    semantics.dispose();
  });
}

class _Renderer implements IamRenderer {
  const _Renderer(this.child);

  final Widget child;

  @override
  Future<IamRenderResult> show({
    required BuildContext context,
    required IamContent content,
    bool showCloseButton = true,
  }) async {
    await showDialog<void>(context: context, builder: (_) => child);
    return const IamRenderResult.dismissed();
  }
}

class _Throws extends StatelessWidget {
  const _Throws();

  @override
  Widget build(BuildContext context) => throw StateError('broken build');
}

class _HasNoSize extends SingleChildRenderObjectWidget {
  const _HasNoSize();

  @override
  RenderObject createRenderObject(BuildContext context) => _NoSizeBox();
}

class _NoSizeBox extends RenderProxyBox {
  @override
  void performLayout() => throw StateError('broken layout');
}
