import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

void main() {
  // Requests fail with status 400 in widget tests, and there is no such asset.
  for (final path in <String>[
    'assets/none.svg',
    'https://example.com/none.svg',
    'assets/none.png',
  ]) {
    testWidgets('an image that cannot load stops spinning: $path', (
      tester,
    ) async {
      await _pump(tester, IamImage(path: path));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    });

    testWidgets('errorBuilder replaces the error tile: $path', (tester) async {
      // Another address, so nothing is left over from the test above.
      await _pump(
        tester,
        buildIamImage(
          path: path.replaceFirst('none', 'gone'),
          errorBuilder: (_, _, _) => const Text('No image'),
        ),
      );
      expect(find.text('No image'), findsOneWidget);
    });
  }
}

/// Shows [image] until it stops loading, which happens outside the fake clock.
Future<void> _pump(WidgetTester tester, Widget image) async {
  // vector_graphics 1.2.0 hands a failed download to errorBuilder and also
  // leaves the same error uncaught.
  await runZonedGuarded(
    () => tester.pumpWidget(MaterialApp(home: image)),
    (_, _) {},
  );
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) return;
  }
}
