import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';
import 'support/images.dart';

const _go = IamCta(label: 'Go');
const _goodUrl = 'https://example.com/a.png';

/// Loading fails outside the fake clock of the test.
Future<void> _untilLoaded(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 100; i++) {
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, renderer) in <(String, IamRenderer)>[
    ('modal', const ModalIamRenderer()),
    ('bottom_sheet', const BottomSheetIamRenderer()),
    ('fullscreen', const FullscreenIamRenderer()),
  ]) {
    for (final path in ['assets/none.png', 'assets/none.svg']) {
      testWidgets('$name without its broken image looks as if it had none: '
          '$path', (tester) async {
        Future<List<Object?>> look(String? imageUrl) async {
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              home: const Scaffold(body: Text('app')),
            ),
          );
          unawaited(
            renderer.show(
              context: tester.element(find.text('app')),
              content: IamContent(
                title: 'A long title ' * 5,
                body: 'Body',
                imageUrl: imageUrl,
                primaryCta: _go,
              ),
            ),
          );
          await _untilLoaded(tester);
          expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
          final close = find.byIcon(Icons.close);
          return [
            for (final text in ['A long title ' * 5, 'Body', 'Go'])
              tester.getRect(find.text(text)),
            tester.getRect(close),
            IconTheme.of(tester.element(close)).color,
          ];
        }

        expect(await look(path), await look(null));
      });
    }
  }

  testWidgets('an IamBody that gets another image shows it', (tester) async {
    await cacheImage(tester, _goodUrl);
    for (final (url, images) in [('assets/none.png', 0), (_goodUrl, 1)]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: IamBody(
              content: IamContent(title: 'Hi', imageUrl: url),
              onPrimaryCta: () {},
              onSecondaryCta: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      await _untilLoaded(tester);
      expect(find.byType(Image), findsNWidgets(images));
    }
  });

  group('image_only_modal with a broken image', () {
    late InMemoryIamStateStore store;
    late Host host;

    Future<void> launch(WidgetTester tester, String path) async {
      host = Host([
        message(
          'm',
          layout: 'image_only_modal',
          frequency: const {},
          link: '/details',
          content: {'imageUrl': path},
        ),
      ]);
      await pumpApp(tester, host);
      final service = IamService.init(
        host,
        store: store = InMemoryIamStateStore(),
      );
      unawaited(service.onAppLaunch());
      await tester.pump();
    }

    tearDown(() => IamService.instance?.dispose());

    void expectClosedByApp() {
      expect(find.byType(Dialog), findsNothing);
      expect(host.events, ['iam_message_shown']);
      expect(host.links, isEmpty);
      final state = store.read('m')!;
      expect(state.impressions, 1);
      expect(state.dismissed, false);
    }

    for (final path in ['assets/none.png', 'assets/none.svg']) {
      testWidgets('closes itself, which is not a dismiss: $path', (
        tester,
      ) async {
        await launch(tester, path);
        await _untilLoaded(tester);
        expectClosedByApp();
        expect(find.text('page /'), findsOneWidget);
      });
    }

    testWidgets('leaves a page on top of it open', (tester) async {
      await launch(tester, 'assets/none.png');
      expect(find.byType(Dialog), findsOneWidget);
      host.navigator.pushNamed('/details');
      await _untilLoaded(tester);
      expectClosedByApp();
      expect(find.text('page /details'), findsOneWidget);

      host.navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('page /'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });
  });
}
