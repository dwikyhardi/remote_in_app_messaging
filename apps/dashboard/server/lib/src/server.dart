import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:sqlite3/sqlite3.dart';

import 'api.dart';
import 'auth.dart';
import 'config.dart';
import 'database.dart';
import 'http.dart';
import 'read_address.dart';
import 'remote_config/remote_config.dart';
import 'store.dart';
import 'web_files.dart';

// The page loads its own files only: untrusted text in a message can neither
// run, nor load or send anything elsewhere.
const _securityHeaders = {
  'content-security-policy':
      "default-src 'self'; script-src 'self'; style-src 'self'; "
      "img-src 'self'; connect-src 'self'; font-src 'self'; "
      "object-src 'none'; base-uri 'self'; form-action 'self'; "
      "frame-ancestors 'none'",
  'x-content-type-options': 'nosniff',
  'referrer-policy': 'no-referrer',
};

/// For the files of the phone preview. Its page runs in a sandboxed frame of
/// the dashboard, so that a message can reach neither the login nor the API. To
/// the browser such a frame belongs to another website, which is why loading
/// these public files needs the second header. Flutter needs WebAssembly and
/// inline styles, and the phone shows the pictures of a message from anywhere.
final Map<String, String> _previewHeaders = {
  ..._securityHeaders,
  'content-security-policy':
      "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; "
      "style-src 'self' 'unsafe-inline'; "
      "img-src 'self' data: blob: http: https:; "
      "connect-src 'self' data: blob: http: https:; "
      "font-src 'self' data:; object-src 'none'; base-uri 'self'; "
      "form-action 'self'; frame-ancestors 'self'",
  'access-control-allow-origin': '*',
};

/// Answers every request of the program.
Handler dashboardHandler({
  required Config config,
  required Database db,
  required Auth auth,
  required RemoteConfigClient remoteConfig,
  DateTime Function() now = DateTime.now,
}) {
  final store = Store(db, now: now);
  final api = Api(
    store: store,
    auth: auth,
    remoteConfig: remoteConfig,
    publicUrl: config.publicUrl,
    trustProxy: config.trustProxy,
  );
  final readAddress = ReadAddress(store);
  final webFiles = WebFiles(Directory(config.webDir));

  Future<Response> answer(Request request) async {
    final path = request.url.pathSegments;
    try {
      switch (path) {
        case ['healthz']:
          store.checkHealth();
          return jsonResponse({'status': 'ok'});
        case ['v1', ...final rest]:
          return readAddress.handle(request, rest);
        case ['api', ...final rest]:
          return await api.handle(request, rest);
        default:
          return await webFiles.handle(request, path);
      }
    } on Object catch (error, stack) {
      stderr.writeln(
        '${request.method} /${request.url.path} failed: '
        '${describeError(error)}\n$stack',
      );
      return const ApiError(
        500,
        'server_error',
        'Something went wrong on the server. Its log says what.',
      ).toResponse();
    }
  }

  return (request) async {
    final response = await answer(request);
    if (!const ['GET', 'HEAD'].contains(request.method)) {
      await discardBody(request);
    }
    final isPreview = request.url.pathSegments.firstOrNull == 'preview';
    return response.change(
      headers: isPreview ? _previewHeaders : _securityHeaders,
    );
  };
}

/// A listening server that can stop without cutting off open requests.
class RunningServer {
  /// Starts to answer on a port from [openPort].
  RunningServer(this._server, Handler handler) {
    _server
      ..idleTimeout = const Duration(minutes: 1)
      ..listen((request) {
        try {
          // What shelf will do. It would log a whole stack trace each time.
          Request(request.method, request.requestedUri);
        } on Object {
          request.response
            ..statusCode = 400
            ..close().ignore();
          return;
        }
        late final Future<void> done;
        done = handleRequest(request, handler, poweredByHeader: null)
            // The client went away before it had the whole answer.
            .catchError((_) {})
            .whenComplete(() => _open.remove(done));
        _open.add(done);
      });
  }

  /// Requests that arrive wait until a [RunningServer] answers them.
  static Future<HttpServer> openPort(Config config) async {
    try {
      return await HttpServer.bind(config.host, config.port);
    } on SocketException catch (error) {
      throw CommandError(
        'Cannot listen on ${config.host} port ${config.port}: '
        '${error.osError?.message ?? error.message}.',
      );
    }
  }

  final HttpServer _server;
  final _open = <Future<void>>{};

  int get port => _server.port;

  Future<void> stop() async {
    final closed = _server.close();
    // Docker waits 10 seconds before it kills a program.
    await Future.wait([
      ..._open,
    ]).timeout(const Duration(seconds: 8), onTimeout: () => const []);
    await _server.close(force: true);
    await closed;
  }
}
