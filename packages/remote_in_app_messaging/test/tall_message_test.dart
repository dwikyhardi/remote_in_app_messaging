import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

const _imageUrl = 'https://example.com/tall.png';
const _go = IamCta(label: 'Go', action: IamActionType.deepLink, url: '/a');
const _later = IamCta(label: 'Later');
const _notch = 47.0;

void main() {
  Future<Future<IamRenderResult>> show(
    WidgetTester tester,
    IamRenderer renderer,
    IamContent content,
  ) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: _notch, bottom: 34)
      ..viewPadding = const FakeViewPadding(top: _notch, bottom: 34);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: const Scaffold(body: Text('app')),
      ),
    );
    final result = renderer.show(
      context: tester.element(find.text('app')),
      content: content,
    );
    await tester.pumpAndSettle();
    return result;
  }

  /// Makes [_imageUrl] load at once as a 9:16 image.
  Future<void> cacheTallImage(WidgetTester tester) async {
    final image = (await tester.runAsync(
      () => createTestImage(width: 1080, height: 1920, cache: false),
    ))!;
    imageCache.putIfAbsent(
      const NetworkImage(_imageUrl),
      () => OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: image)),
      ),
    );
    addTearDown(imageCache.clear);
  }

  for (final (name, renderer) in [
    ('modal', const ModalIamRenderer()),
    ('bottom_sheet', const BottomSheetIamRenderer()),
  ]) {
    group(name, () {
      for (final scrollable in [null, false, true]) {
        for (final (what, content) in [
          (
            'a tall image',
            const IamContent(title: 'Hi', imageUrl: _imageUrl),
          ),
          ('a long text', IamContent(title: 'Hi', body: 'Read this. ' * 300)),
        ]) {
          testWidgets('$what leaves both buttons in reach, '
              'scrollable: $scrollable', (tester) async {
            await cacheTallImage(tester);
            for (final cta in [_go, _later]) {
              final result = await show(
                tester,
                renderer,
                content.copyWith(
                  primaryCta: _go,
                  secondaryCta: _later,
                  style: IamBodyStyle(scrollable: scrollable),
                ),
              );
              expect(tester.takeException(), isNull);
              expect(
                tester.getTopLeft(find.byType(IamBody)).dy,
                greaterThanOrEqualTo(_notch),
              );

              await tester.dragUntilVisible(
                find.text(cta.label).hitTestable(),
                find.byType(SingleChildScrollView),
                const Offset(0, -200),
              );
              await tester.pumpAndSettle();
              await tester.tap(find.text(cta.label));
              await tester.pumpAndSettle();
              expect((await result).cta, cta);
            }
          });
        }
      }

      testWidgets('a short message stays small when it may scroll', (
        tester,
      ) async {
        final heights = <double>{};
        for (final scrollable in [null, false, true]) {
          unawaited(
            await show(
              tester,
              renderer,
              IamContent(
                title: 'Hi',
                body: 'Short',
                primaryCta: _go,
                style: IamBodyStyle(scrollable: scrollable),
              ),
            ),
          );
          heights.add(tester.getSize(find.byType(IamBody)).height);
        }
        expect(heights.single, lessThan(250));
      });
    });
  }

  testWidgets('a tall sheet stays below the status bar', (tester) async {
    unawaited(
      await show(
        tester,
        const BottomSheetIamRenderer(),
        IamContent(title: 'Hi', body: 'Read this. ' * 300, primaryCta: _go),
      ),
    );
    expect(tester.getTopLeft(find.byType(BottomSheet)).dy, _notch);
  });

  testWidgets('scrollable: false puts a fullscreen message at the top', (
    tester,
  ) async {
    unawaited(
      await show(
        tester,
        const FullscreenIamRenderer(),
        const IamContent(
          title: 'Hi',
          style: IamBodyStyle(scrollable: false),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('Hi')).dy, _notch + 20);
  });
}
