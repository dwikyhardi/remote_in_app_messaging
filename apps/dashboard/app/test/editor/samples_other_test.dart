import 'dart:io';

import 'harness.dart';

void main() {
  Directory('../samples/invalid').listSync().whereType<File>().forEach(
    testKeepsFile,
  );
  testKeepsFile(
    File(
      '../../../packages/remote_in_app_messaging/example/assets/'
      'remote_messages.json',
    ),
  );
}
