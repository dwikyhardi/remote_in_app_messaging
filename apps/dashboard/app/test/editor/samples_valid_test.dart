import 'dart:io';

import 'harness.dart';

void main() {
  Directory('../samples/valid').listSync().whereType<File>().forEach(
    testKeepsFile,
  );
}
