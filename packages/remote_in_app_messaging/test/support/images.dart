import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Makes the image at [url] load at once. Without this, no image loads in a
/// test.
Future<void> cacheImage(
  WidgetTester tester,
  String url, {
  int width = 100,
  int height = 100,
}) async {
  final image = (await tester.runAsync(
    () => createTestImage(width: width, height: height, cache: false),
  ))!;
  imageCache.putIfAbsent(
    NetworkImage(url),
    () => OneFrameImageStreamCompleter(
      SynchronousFuture(ImageInfo(image: image)),
    ),
  );
  addTearDown(imageCache.clear);
}
