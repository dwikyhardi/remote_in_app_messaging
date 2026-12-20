import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart';

/// Takes away the text index.html shows while the app loads, so that screen
/// readers do not keep reading it.
void removeLoadingText() => document.getElementById('loading')?.remove();

void downloadText(String name, String text) {
  final url = URL.createObjectURL(
    Blob([text.toJS].toJS, BlobPropertyBag(type: 'application/json')),
  );
  HTMLAnchorElement()
    ..href = url
    ..download = name
    ..click();
  // Not revoked, because some browsers read it only after this returns. It
  // goes away with the tab.
}

/// Null when the user picked nothing.
Future<({String name, String text})?> pickTextFile() {
  final picked = Completer<({String name, String text})?>();
  final input = HTMLInputElement()
    ..type = 'file'
    ..accept = '.json,application/json';
  input
    ..addEventListener(
      'change',
      (Event _) {
        final file = input.files?.item(0);
        if (file == null) return picked.complete(null);
        picked.complete(
          file.text().toDart.then(
            (text) => (name: file.name, text: text.toDart),
          ),
        );
      }.toJS,
    )
    ..addEventListener(
      'cancel',
      (Event _) {
        picked.complete(null);
      }.toJS,
    )
    ..click();
  return picked.future;
}
