/// The phone of the dashboard's preview. `web/src/preview/panel.tsx` shows this
/// page in a sandboxed frame and writes everything around the phone itself.
///
/// The page sends JSON text: `{"message": {...}, "variant": 0, "isSmall":
/// false, "isDark": false, "again": 0}`. This answers with JSON text:
/// `{"ready": true}` once, then [PhoneFacts] whenever they change.
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'preview/phone.dart';

void main() {
  // The frame shares the browser's history with the page: leave it alone.
  ui_web.urlStrategy = null;
  // Flutter focuses its view on every tap, which would take the keyboard from
  // the form around the frame. Without a tabindex the view cannot be focused.
  web.document.querySelector('flutter-view')?.removeAttribute('tabindex');
  runApp(const _Preview());
}

void _tell(Map<String, Object?> facts) =>
    // Only the dashboard may hold this frame: see the server's frame-ancestors.
    web.window.parent?.postMessage(jsonEncode(facts).toJS, '*'.toJS);

class _Preview extends StatefulWidget {
  const _Preview();

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late final JSFunction _listener = _hear.toJS;
  Map<String, dynamic>? _asked;

  @override
  void initState() {
    super.initState();
    web.window.addEventListener('message', _listener);
    _tell({'ready': true});
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    super.dispose();
  }

  void _hear(web.MessageEvent event) {
    if (!event.source.strictEquals(web.window.parent).toDart) return;
    if (event.data case final JSString text) {
      if (jsonDecode(text.toDart)
          case {
                'message': Map<String, dynamic> _,
                'variant': int _,
                'isSmall': bool _,
                'isDark': bool _,
                'again': int _,
              } &&
              final Map<String, dynamic> asked) {
        setState(() => _asked = asked);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final asked = _asked;
    if (asked == null) return const SizedBox.expand();
    return Phone(
      message: asked['message'] as Map<String, dynamic>,
      variant: asked['variant'] as int,
      isSmall: asked['isSmall'] as bool,
      isDark: asked['isDark'] as bool,
      again: asked['again'] as int,
      onFacts: (facts) => _tell({
        'instead': facts.instead,
        'isClosed': facts.isClosed,
        'tapped': facts.tapped,
        'notes': facts.notes,
      }),
    );
  }
}
