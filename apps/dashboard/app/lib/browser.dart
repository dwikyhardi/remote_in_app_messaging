/// The few things only a browser can do. Tests run without one.
library;

export 'browser_stub.dart' if (dart.library.js_interop) 'browser_web.dart';
