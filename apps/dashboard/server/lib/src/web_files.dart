import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';

import 'http.dart';

/// Serves the built web app. Only files found at start have an address, so no
/// request can reach anything else.
class WebFiles {
  WebFiles(Directory folder) {
    if (!folder.existsSync()) return;
    for (final file in folder.listSync(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      final path = p.split(p.relative(file.path, from: folder.path));
      _files[path.join('/')] = _WebFile(file);
    }
  }

  final _files = <String, _WebFile>{};

  Future<Response> handle(Request request, List<String> path) async {
    final isHead = request.method == 'HEAD';
    if (!isHead && request.method != 'GET') return _notFound;
    final address = path.isEmpty ? 'index.html' : path.join('/');
    final file = _files[address];
    if (file == null) return path.isEmpty ? _noWebApp : _notFound;

    final accepted = _encodings(request.headers['accept-encoding'] ?? '');
    final (served, encoding) = switch ((
      _files['$address.br'],
      _files['$address.gz'],
    )) {
      (final br?, _) when accepted.contains('br') => (br, 'br'),
      (_, final gz?) when accepted.contains('gzip') => (gz, 'gzip'),
      _ => (file, null),
    };
    final etag = await served.etag;
    final headers = {
      'etag': etag,
      // The page's own files in assets/ carry a hash of their content in
      // their name, so a new version never reuses one of their names.
      'cache-control': address.startsWith('assets/')
          ? 'public, max-age=31536000, immutable'
          : 'no-cache',
      'vary': 'Accept-Encoding',
    };
    if (etagMatches(request.headers['if-none-match'], etag)) {
      return Response.notModified(headers: headers);
    }
    return Response.ok(
      isHead ? const Stream<List<int>>.empty() : served.file.openRead(),
      headers: {
        ...headers,
        'content-type':
            _types[p.extension(address).toLowerCase()] ??
            'application/octet-stream',
        'content-length': '${served.file.lengthSync()}',
        'content-encoding': ?encoding,
      },
    );
  }

  static Set<String> _encodings(String header) => {
    for (final entry in header.toLowerCase().split(','))
      if (!entry.contains(RegExp(r';\s*q=0(\.0*)?\s*$')))
        entry.split(';').first.trim(),
  };

  static Response get _notFound => Response.notFound(
    'This page does not exist.\n',
    headers: {'content-type': 'text/plain; charset=utf-8'},
  );

  static Response get _noWebApp => Response.ok(
    'The server is running, but the built web app was not found.\n'
    'Set IAM_WEB_DIR to the folder that holds its index.html, and restart.\n',
    headers: {'content-type': 'text/plain; charset=utf-8'},
  );

  static const _types = {
    '.html': 'text/html; charset=utf-8',
    '.js': 'text/javascript; charset=utf-8',
    '.mjs': 'text/javascript; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.map': 'application/json; charset=utf-8',
    '.txt': 'text/plain; charset=utf-8',
    '.wasm': 'application/wasm',
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.gif': 'image/gif',
    '.webp': 'image/webp',
    '.svg': 'image/svg+xml',
    '.ico': 'image/x-icon',
    '.ttf': 'font/ttf',
    '.otf': 'font/otf',
    '.woff': 'font/woff',
    '.woff2': 'font/woff2',
  };
}

class _WebFile {
  _WebFile(this.file);

  final File file;

  String? _etag;

  /// Of the content, because container images can give every build the same
  /// file times. Kept only once it worked.
  Future<String> get etag async =>
      _etag ??= '"${await sha256.bind(file.openRead()).first}"';
}
