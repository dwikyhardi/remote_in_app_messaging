import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/images.dart';

Future<void> _show(
  WidgetTester tester,
  IamRenderer renderer,
  IamContent content, {
  ThemeData? theme,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: theme,
      home: const Scaffold(body: Text('App')),
    ),
  );
  unawaited(
    renderer.show(context: tester.element(find.text('App')), content: content),
  );
  await tester.pump();
  // Not pumpAndSettle: an image that is still loading spins forever.
  await tester.pump(const Duration(seconds: 1));
}

const _go = IamCta(label: 'Go');

void main() {
  testWidgets('a short modal without a button is centered', (tester) async {
    await _show(
      tester,
      const ModalIamRenderer(),
      const IamContent(title: 'Hi', body: 'You'),
    );
    for (final text in ['Hi', 'You']) {
      expect(tester.getCenter(find.text(text)).dx, 195);
    }
  });

  group('the first text and the close button do not overlap:', () {
    for (final (name, renderer) in <(String, IamRenderer)>[
      ('modal', const ModalIamRenderer()),
      ('bottom sheet', const BottomSheetIamRenderer()),
    ]) {
      for (final (align, corner) in [
        (null, null),
        (IamTextAlign.start, IamNamedAlignment.topRight),
        (IamTextAlign.start, IamNamedAlignment.topLeft),
      ]) {
        for (final isTitle in [true, false]) {
          testWidgets('$name, ${isTitle ? 'title' : 'body'}, '
              '${align?.name}, ${corner?.name}', (tester) async {
            // Every length, because it depends on where the line breaks.
            for (var length = 10; length < 30; length++) {
              final text = 'n' * length;
              await _show(
                tester,
                renderer,
                IamContent(
                  title: isTitle ? text : '',
                  body: isTitle ? '' : text,
                  primaryCta: _go,
                  style: IamBodyStyle(
                    textAlign: align,
                    closeButtonAlignment: IamAlignment(named: corner),
                  ),
                ),
              );
              final paragraph = tester.renderObject<RenderParagraph>(
                find.text(text),
              );
              final origin = paragraph.localToGlobal(Offset.zero);
              final close = tester.getRect(find.byIcon(Icons.close));
              for (final box in paragraph.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: length),
              )) {
                expect(
                  box.toRect().shift(origin).overlaps(close),
                  isFalse,
                  reason: '$length letters',
                );
              }
            }
          });
        }
      }
    }
  });

  testWidgets('a title at the start stays in line with the body', (
    tester,
  ) async {
    for (final align in [
      IamCrossAxisAlignment.start,
      IamCrossAxisAlignment.baseline,
    ]) {
      await _show(
        tester,
        const BottomSheetIamRenderer(),
        IamContent(
          title: 'T',
          body: 'B',
          style: IamBodyStyle(crossAxisAlignment: align),
        ),
      );
      expect(
        tester.getTopLeft(find.text('T')).dx,
        tester.getTopLeft(find.text('B')).dx,
        reason: align.name,
      );
    }
  });

  testWidgets('a long title at the start of a modal stays in line with the '
      'body', (tester) async {
    final title = 'title ' * 20;
    final body = 'body ' * 100;
    await _show(
      tester,
      const ModalIamRenderer(),
      IamContent(
        title: title,
        body: body,
        style: const IamBodyStyle(textAlign: IamTextAlign.start),
      ),
    );
    // Not exact: each text is as wide as its longest line, and centered.
    expect(
      tester.getTopLeft(find.text(title)).dx,
      moreOrLessEquals(tester.getTopLeft(find.text(body)).dx, epsilon: 12),
    );
  });

  testWidgets('the title keeps the full width when nothing is beside it', (
    tester,
  ) async {
    for (final style in const [
      IamBodyStyle(showCloseButton: false),
      IamBodyStyle(
        closeButtonAlignment: IamAlignment(
          named: IamNamedAlignment.bottomRight,
        ),
      ),
      IamBodyStyle(
        padding: IamEdgeInsets(top: 60, left: 20, right: 20, bottom: 20),
      ),
    ]) {
      await _show(
        tester,
        const BottomSheetIamRenderer(),
        IamContent(title: 'Hello', style: style),
      );
      expect(tester.getSize(find.text('Hello')).width, 350, reason: '$style');
    }
  });

  group('the text style of a button', () {
    final theme = ThemeData(
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          textStyle: const TextStyle(fontSize: 19, fontFamily: 'Brand'),
        ),
      ),
    );

    Future<TextStyle> labelStyle(
      WidgetTester tester,
      IamTextStyle? style,
    ) async {
      await _show(
        tester,
        const ModalIamRenderer(),
        IamContent(
          primaryCta: IamCta(
            label: 'Go',
            style: IamCtaButtonStyle(textStyle: style),
          ),
        ),
        theme: theme,
      );
      return tester.renderObject<RenderParagraph>(find.text('Go')).text.style!;
    }

    testWidgets('adds to the theme', (tester) async {
      final style = await labelStyle(
        tester,
        const IamTextStyle(fontWeight: IamFontWeight.w900, color: '#FF0000'),
      );
      expect(style.fontSize, 19);
      expect(style.fontFamily, 'Brand');
      expect(style.fontWeight, FontWeight.w900);
      expect(style.color, const Color(0xFFFF0000));
    });

    testWidgets('wins over the theme', (tester) async {
      final style = await labelStyle(tester, const IamTextStyle(fontSize: 30));
      expect(style.fontSize, 30);
      expect(style.fontFamily, 'Brand');
    });
  });

  testWidgets('a button size with only a width keeps the height of 44', (
    tester,
  ) async {
    await _show(
      tester,
      const ModalIamRenderer(),
      const IamContent(
        primaryCta: _go,
        style: IamBodyStyle(ctaMinimumSize: IamSize(width: 100)),
      ),
      theme: ThemeData(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
    );
    expect(tester.getSize(find.byType(ElevatedButton)).height, 44);
  });

  test('a malformed color is null', () {
    for (final text in ['-12345', '+fffff', '12#3456', '#-1234567', '0x1234']) {
      expect(parseIamColor(text), isNull, reason: text);
    }
    for (final text in ['#112233', '112233', ' #FF112233 ']) {
      expect(parseIamColor(text), const Color(0xFF112233), reason: text);
    }
  });

  test('images are recognized by their address', () {
    bool isSvg(String path) => buildIamImage(path: path) is SvgPicture;
    ImageProvider provider(String path) =>
        (buildIamImage(path: path) as Image).image;

    expect(isSvg('https://example.com/a.svg?alt=media&token=1'), isTrue);
    expect(isSvg('https://example.com/a.SVG#part'), isTrue);
    expect(isSvg('https://example.com/draw?file=a.svg'), isTrue);
    expect(isSvg('https://example.com/a.svg.png'), isFalse);
    expect(provider('HTTPS://example.com/a.png'), isA<NetworkImage>());
    expect(provider('assets/a.png'), isA<AssetImage>());
  });

  testWidgets('a .svg address with a query may give another format', (
    tester,
  ) async {
    Future<void> pump(String path, Finder result) async {
      await tester.pumpWidget(MaterialApp(home: buildIamImage(path: path)));
      for (var i = 0; i < 200 && result.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(result, findsOneWidget);
    }

    await pump('assets/none.svg', find.byIcon(Icons.broken_image_outlined));
    expect(find.byType(Image), findsNothing);
    await pump('assets/none.svg?fm=png', find.byType(Image));
  });

  testWidgets('a screen reader reads a tappable image as a button', (
    tester,
  ) async {
    const imageUrl = 'https://example.com/a.png';
    await cacheImage(tester, imageUrl);
    final semantics = tester.ensureSemantics();
    await _show(
      tester,
      const ImageOnlyModalIamRenderer(),
      const IamContent(imageUrl: imageUrl, primaryCta: _go),
    );
    final node = tester.getSemantics(find.bySemanticsLabel('Go'));
    expect(
      node,
      isSemantics(label: 'Go', isButton: true, hasTapAction: true),
    );
    // The image itself, not the dialog around it.
    expect(node.rect.size, tester.getSize(find.byType(IamImage)));
    semantics.dispose();
  });
}
