import 'dart:js_interop';

import 'package:web/web.dart';

/// Makes the browser ask before it closes the page while [hasChanges].
/// Returns a function that stops it.
void Function() guardPage(bool Function() hasChanges) {
  final listener = (BeforeUnloadEvent event) {
    if (hasChanges()) event.preventDefault();
  }.toJS;
  window.addEventListener('beforeunload', listener);
  return () => window.removeEventListener('beforeunload', listener);
}
