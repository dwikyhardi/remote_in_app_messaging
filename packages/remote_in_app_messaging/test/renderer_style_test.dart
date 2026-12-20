import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

const Map<String, IamRenderer> _renderers = <String, IamRenderer>{
  'modal': ModalIamRenderer(),
  'bottom sheet': BottomSheetIamRenderer(),
  'fullscreen': FullscreenIamRenderer(),
  'image-only modal': ImageOnlyModalIamRenderer(),
};

const Key _screen = Key('screen');

Future<void> _show(
  WidgetTester tester,
  IamRenderer renderer,
  IamContent content, {
  bool showCloseButton = true,
}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: _screen,
      child: MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        home: const Scaffold(body: Text('App')),
      ),
    ),
  );
  unawaited(
    renderer.show(
      context: tester.element(find.text('App')),
      content: content,
      showCloseButton: showCloseButton,
    ),
  );
  await tester.pump();
  // Not pumpAndSettle: an image that is still loading spins forever.
  await tester.pump(const Duration(seconds: 1));
}

/// Colors on the screen, at logical positions.
Future<List<Color>> _colorsAt(WidgetTester tester, List<Offset> points) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_screen),
  );
  final result = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!;
    final colors = <Color>[
      for (final Offset point in points)
        () {
          final at = (point.dy.floor() * image.width + point.dx.floor()) * 4;
          return Color.fromARGB(
            bytes.getUint8(at + 3),
            bytes.getUint8(at),
            bytes.getUint8(at + 1),
            bytes.getUint8(at + 2),
          );
        }(),
    ];
    image.dispose();
    return colors;
  });
  return result!;
}

/// The colored part. [BottomSheet] itself is as wide as the screen.
Rect _sheet(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Material),
      )
      .first,
);

IamContent _colored(String color) => IamContent(
  title: 'Title',
  body: 'Body',
  style: IamBodyStyle(backgroundColor: color),
);

void main() {
  group('style.backgroundColor', () {
    const red = Color(0xFFFF0000);

    testWidgets('keeps the rounded corners of the modal', (tester) async {
      await _show(tester, const ModalIamRenderer(), _colored('#FF0000'));
      final box = tester.getRect(find.byType(IamBody));
      final colors = await _colorsAt(tester, <Offset>[
        box.topLeft + const Offset(2, 2),
        box.topRight + const Offset(-3, 2),
        box.bottomLeft + const Offset(2, -3),
        box.bottomRight + const Offset(-3, -3),
        box.topCenter + const Offset(0, 4),
      ]);
      expect(colors.take(4), everyElement(isNot(red)));
      expect(colors.last, red);
    });

    // Half see-through too: the color must not be painted twice anywhere.
    for (final color in <String>['#FF0000', '#80FF0000']) {
      testWidgets('$color fills the whole bottom sheet', (tester) async {
        tester.view.padding = const FakeViewPadding(bottom: 90);
        addTearDown(tester.view.reset);
        await _show(tester, const BottomSheetIamRenderer(), _colored(color));
        final body = tester.getRect(find.byType(IamBody));
        final sheet = _sheet(tester);
        expect(body.top - sheet.top, greaterThan(20));
        expect(sheet.bottom - body.bottom, greaterThan(20));
        final colors = await _colorsAt(tester, <Offset>[
          body.topLeft + const Offset(4, 8),
          Offset(sheet.left + 60, sheet.top + 8),
          sheet.bottomLeft + const Offset(4, -8),
        ]);
        expect(colors.toSet(), hasLength(1));
        expect(
          colors.first,
          isSameColorAs(
            Color.alphaBlend(
              parseIamColor(color)!,
              ThemeData().colorScheme.surfaceContainerLow,
            ),
            threshold: 0.01,
          ),
        );
      });

      testWidgets('$color fills the whole full screen', (tester) async {
        tester.view.padding = const FakeViewPadding(top: 120, bottom: 90);
        addTearDown(tester.view.reset);
        await _show(tester, const FullscreenIamRenderer(), _colored(color));
        final screen = tester.getRect(find.byKey(_screen));
        final colors = await _colorsAt(tester, <Offset>[
          screen.centerLeft + const Offset(4, 0),
          screen.topLeft + const Offset(4, 4),
          screen.bottomLeft + const Offset(4, -4),
        ]);
        expect(colors.toSet(), hasLength(1));
        expect(
          colors.first,
          isSameColorAs(
            Color.alphaBlend(
              parseIamColor(color)!,
              ThemeData().scaffoldBackgroundColor,
            ),
            threshold: 0.01,
          ),
        );
      });
    }

    testWidgets('leaves the theme alone when it is missing', (tester) async {
      await _show(
        tester,
        const BottomSheetIamRenderer(),
        const IamContent(title: 'Title'),
      );
      final sheet = _sheet(tester);
      final colors = await _colorsAt(tester, <Offset>[
        Offset(sheet.left + 60, sheet.top + 8),
      ]);
      expect(
        colors.single,
        isSameColorAs(ThemeData().colorScheme.surfaceContainerLow),
      );
    });
  });

  group('style.showCloseButton', () {
    const image = 'assets/none.png';
    for (final MapEntry(key: name, value: renderer) in _renderers.entries) {
      testWidgets('false hides the button of one variant: $name', (
        tester,
      ) async {
        await _show(
          tester,
          renderer,
          const IamContent(
            imageUrl: image,
            style: IamBodyStyle(showCloseButton: false),
          ),
        );
        expect(find.byIcon(Icons.close), findsNothing);
      });

      testWidgets(
        'true does not bring back a button the message hides: $name',
        (
          tester,
        ) async {
          await _show(
            tester,
            renderer,
            const IamContent(
              imageUrl: image,
              style: IamBodyStyle(showCloseButton: true),
            ),
            showCloseButton: false,
          );
          expect(find.byIcon(Icons.close), findsNothing);
        },
      );

      testWidgets('missing keeps the button: $name', (tester) async {
        await _show(
          tester,
          renderer,
          const IamContent(imageUrl: image, style: IamBodyStyle()),
        );
        expect(find.byIcon(Icons.close), findsOneWidget);
      });
    }
  });

  for (final name in <String>['bottom sheet', 'fullscreen']) {
    testWidgets('crossAxisAlignment baseline draws like start: $name', (
      tester,
    ) async {
      Future<Rect> titleWith(IamCrossAxisAlignment alignment) async {
        await _show(
          tester,
          _renderers[name]!,
          IamContent(
            title: 'Title',
            body: 'A much longer text below the title',
            style: IamBodyStyle(crossAxisAlignment: alignment),
          ),
        );
        expect(tester.takeException(), isNull);
        return tester.getRect(find.text('Title'));
      }

      expect(
        await titleWith(IamCrossAxisAlignment.baseline),
        await titleWith(IamCrossAxisAlignment.start),
      );
    });
  }

  testWidgets('minimumSize of a button counts until ctaMinimumSize is set', (
    tester,
  ) async {
    Future<double> heightWith(IamBodyStyle? style) async {
      await _show(
        tester,
        const ModalIamRenderer(),
        IamContent(
          title: 'Title',
          primaryCta: const IamCta(
            label: 'Go',
            style: IamCtaButtonStyle(minimumSize: IamSize(height: 90)),
          ),
          style: style,
        ),
      );
      return tester.getSize(find.byType(ElevatedButton)).height;
    }

    expect(await heightWith(null), 90);
    expect(
      await heightWith(const IamBodyStyle(ctaMinimumSize: IamSize(height: 60))),
      60,
    );
  });
}
