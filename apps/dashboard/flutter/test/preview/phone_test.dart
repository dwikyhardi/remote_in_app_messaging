import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_flutter/preview/phone.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

// The page around the phone is tested in web/tests/preview.test.ts.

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

typedef Asked = ({
  Map<String, dynamic> message,
  int variant,
  bool isSmall,
  bool isDark,
  int again,
});

Finder marked(String identifier) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.identifier == identifier,
);

Finder inPhone(Finder finder) =>
    find.descendant(of: find.byType(Phone), matching: finder);

void main() {
  late ValueNotifier<Asked> asked;
  late List<PhoneFacts> told;
  PhoneFacts facts() => told.last;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(
    WidgetTester tester, {
    Map<IamLayout, IamRenderer>? renderers,
  }) async {
    tester.view
      ..physicalSize = const Size(348, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    asked = ValueNotifier((
      message: message(),
      variant: 0,
      isSmall: false,
      isDark: false,
      again: 0,
    ));
    addTearDown(asked.dispose);
    told = [];
    await tester.pumpWidget(
      ValueListenableBuilder(
        key: UniqueKey(),
        valueListenable: asked,
        builder: (context, a, _) => renderers == null
            ? Phone(
                message: a.message,
                variant: a.variant,
                isSmall: a.isSmall,
                isDark: a.isDark,
                again: a.again,
                onFacts: told.add,
              )
            : Phone(
                message: a.message,
                variant: a.variant,
                onFacts: told.add,
                renderers: renderers,
              ),
      ),
    );
    await settle(tester);
  }

  Future<void> show(
    WidgetTester tester,
    Map<String, dynamic> raw, {
    int variant = 0,
  }) async {
    final a = asked.value;
    asked.value = (
      message: raw,
      variant: variant,
      isSmall: a.isSmall,
      isDark: a.isDark,
      again: a.again,
    );
    await settle(tester);
  }

  /// Pictures load in real time, not in the test's own time.
  Future<void> waitFor(WidgetTester tester, bool Function() isDone) async {
    for (var i = 0; i < 100 && !isDone(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(isDone(), isTrue);
  }

  for (final (layout, frame) in [
    ('modal', Dialog),
    ('bottom_sheet', BottomSheet),
    ('fullscreen', IamBody),
  ]) {
    testWidgets('draws $layout', (tester) async {
      await start(tester);
      await show(tester, message(layout: layout));
      expect(inPhone(find.byType(frame)), findsOneWidget);
      for (final id in [
        'iam-title',
        'iam-body-content',
        'iam-primary-cta',
        'iam-secondary-cta',
        'iam-close-button',
      ]) {
        expect(inPhone(marked(id)), findsOneWidget);
      }
      expect(facts().instead, isNull);
      expect(facts().tapped, isNull);
      expect(facts().notes, isEmpty);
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
    expect(inPhone(find.byType(IamImage)), findsOneWidget);
    expect(facts().notes.single, contains('file inside your app'));
    await waitFor(
      tester,
      () => find
          .byWidgetPredicate((w) => w is RawImage && w.image != null)
          .evaluate()
          .isNotEmpty,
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
      () => find
          .descendant(
            of: find.byType(IamImage),
            matching: find.byType(FittedBox),
          )
          .evaluate()
          .isNotEmpty,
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
    expect(inPhone(find.text('First')), findsOneWidget);
    await show(tester, raw, variant: 1);
    expect(inPhone(find.text('Second')), findsOneWidget);
    expect(find.text('First'), findsNothing);
    await show(tester, raw, variant: 7);
    expect(facts().instead!.single, contains('no content yet'));
    expect(find.byType(IamBody), findsNothing);
  });

  testWidgets('never takes the focus and never stacks messages', (
    tester,
  ) async {
    await start(tester);
    final focus = FocusManager.instance.primaryFocus;
    for (final layout in ['modal', 'bottom_sheet', 'fullscreen']) {
      await show(tester, message(layout: layout));
      expect(FocusManager.instance.primaryFocus, focus);
    }
    for (final text in ['H', 'Hi', 'Hi t', 'Hi th', 'Hi there']) {
      asked.value = (
        message: message(layout: 'fullscreen', content: {'title': text}),
        variant: 0,
        isSmall: false,
        isDark: false,
        again: 0,
      );
      await tester.pump();
      await tester.pump();
      // Swapped at once: one message, no entrance animation.
      expect(inPhone(find.byType(IamBody)), findsOneWidget);
      final fade = ModalRoute.of(tester.element(find.byType(IamBody)));
      expect(fade!.animation!.value, 1);
      expect(FocusManager.instance.primaryFocus, focus);
    }
    expect(
      find.descendant(of: marked('iam-title'), matching: find.text('Hi there')),
      findsOneWidget,
    );
  });

  testWidgets('the back button of the browser leaves the phone alone', (
    tester,
  ) async {
    await start(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(inPhone(find.byType(IamBody)), findsOneWidget);
  });

  testWidgets('a tapped button opens nothing and the message returns', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(marked('iam-primary-cta'));
    await settle(tester);
    expect(facts().tapped, 'Would open: /card');
    expect(inPhone(find.byType(IamBody)), findsOneWidget);
    await tester.tap(marked('iam-secondary-cta'));
    await settle(tester);
    expect(facts().tapped, 'Would close the message.');
    expect(inPhone(find.byType(IamBody)), findsOneWidget);
    await show(
      tester,
      message(
        content: {
          'primaryCta': {'label': 'Go', 'action': 'deep_link'},
        },
      ),
    );
    expect(facts().tapped, isNull, reason: 'a new message forgets the tap');
    await tester.tap(marked('iam-primary-cta'));
    await settle(tester);
    expect(facts().tapped, 'Would open nothing: this button has no address.');
  });

  testWidgets('a closed message shows again when the page asks', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(marked('iam-close-button'));
    await settle(tester);
    expect(facts().isClosed, isTrue);
    expect(find.byType(IamBody), findsNothing);
    final a = asked.value;
    asked.value = (
      message: a.message,
      variant: a.variant,
      isSmall: a.isSmall,
      isDark: a.isDark,
      again: 1,
    );
    await settle(tester);
    expect(facts().isClosed, isFalse);
    expect(inPhone(find.byType(IamBody)), findsOneWidget);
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
        'A size above 10000 is too large to draw.',
      ),
    ]) {
      await show(tester, raw);
      expect(tester.takeException(), isNull);
      expect(facts().instead!.join(' '), contains(words), reason: words);
      expect(facts().notes, isEmpty);
      expect(find.byType(IamBody), findsNothing);
      await show(tester, message());
      expect(facts().instead, isNull);
      expect(inPhone(find.byType(IamBody)), findsOneWidget);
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
      expect(facts().instead, isNull);
      expect(inPhone(find.byType(IamBody)), findsOneWidget);
    }
  });

  testWidgets('recovers when Flutter fails to draw the message', (
    tester,
  ) async {
    for (final broken in [const _Throws(), const _HasNoSize()]) {
      await start(tester, renderers: {.modal: _Renderer(broken)});
      expect(tester.takeException(), isNotNull);
      expect(facts().instead!.single, contains('cannot be drawn'));
      expect(find.byWidget(broken), findsNothing);
      await settle(tester);
      expect(tester.takeException(), isNull);
      // The same message stays that way; a changed one is tried again.
      await show(tester, message());
      expect(facts().instead!.single, contains('cannot be drawn'));
      await show(tester, message(content: {'title': 'Other'}));
      expect(tester.takeException(), isNotNull);
    }
  });

  testWidgets('explains a picture that does not load', (tester) async {
    await start(tester);
    for (final file in ['a.png', 'a.svg']) {
      await show(
        tester,
        message(content: {'imageUrl': 'https://example.com/$file'}),
      );
      await waitFor(
        tester,
        () => facts().notes.any((n) => n.contains('could not load')),
      );
      await show(tester, message());
      expect(facts().notes, isEmpty);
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
            'bodyStyle': {'fontFamily': 'Plain'},
          },
        },
      ),
    );
    expect(
      facts().notes.single,
      'The font "Fancy", "Plain" is part of your app. The preview uses the '
      'default font instead.',
    );
  });

  testWidgets('switches size and brightness', (tester) async {
    await start(tester);
    BuildContext inside() => tester.element(find.byType(IamBody));
    expect(MediaQuery.sizeOf(inside()), const Size(390, 844));
    expect(Theme.of(inside()).brightness, Brightness.light);
    final a = asked.value;
    asked.value = (
      message: a.message,
      variant: a.variant,
      isSmall: true,
      isDark: true,
      again: a.again,
    );
    await settle(tester);
    expect(MediaQuery.sizeOf(inside()), const Size(360, 640));
    expect(Theme.of(inside()).brightness, Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tells the page only what changed', (tester) async {
    await start(tester);
    expect(told, hasLength(1));
    await show(tester, message());
    await show(tester, Map.of(message()));
    expect(told, hasLength(1));
  });

  testWidgets('is a picture for screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    expect(find.semantics.byLabel('Hello'), findsNothing);
    expect(find.semantics.byLabel('Open'), findsNothing);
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
