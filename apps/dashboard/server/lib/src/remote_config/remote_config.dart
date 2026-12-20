import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as p;

import 'template.dart';

const _scope = 'https://www.googleapis.com/auth/firebase.remoteconfig';
const int _maxKeyFileBytes = 64 * 1024;

/// Far above the largest template Google's limits allow.
const int _maxAnswerBytes = 32 * 1024 * 1024;

final RegExp _projectIdPattern = RegExp(r'^[a-z0-9][a-z0-9.:-]{0,99}$');

/// A service account key file the server found. Never carries the private key.
class FirebaseKeyInfo {
  const FirebaseKeyInfo({required this.name, required this.projectId});

  /// File name without `.json`.
  final String name;
  final String projectId;

  Map<String, dynamic> toJson() => {'name': name, 'projectId': projectId};
}

/// What a push would do to the project's Remote Config template.
class RemoteConfigPreview {
  const RemoteConfigPreview({
    required this.etag,
    required this.parameterExists,
    required this.group,
    required this.before,
    required this.after,
    required this.conditions,
    required this.totalChars,
    required this.limitChars,
  });

  /// Send this back when pushing, so a change made elsewhere is never lost.
  final String etag;
  final bool parameterExists;

  /// Parameter group that holds the parameter, or null for the top level.
  final String? group;
  final String? before;
  final String after;

  /// Conditions whose own value for this parameter still wins for some users.
  final List<String> conditions;
  final int totalChars;
  final int limitChars;

  Map<String, dynamic> toJson() => {
    'etag': etag,
    'parameterExists': parameterExists,
    'group': group,
    'before': before,
    'after': after,
    'conditions': conditions,
    'totalChars': totalChars,
    'limitChars': limitChars,
  };
}

/// [code] is one of: `key_not_found`, `key_invalid`, `auth_failed`,
/// `remote_changed`, `too_large`, `rejected`, `unreachable`.
class RemoteConfigException implements Exception {
  const RemoteConfigException(this.code, this.message);

  final String code;

  /// Plain sentence, safe to show. Never holds key material or a token.
  final String message;

  @override
  String toString() => 'RemoteConfigException($code): $message';
}

/// Talks to the Firebase Remote Config REST API.
///
/// Each call opens its own connection and closes it, so nothing stays open
/// between calls.
class RemoteConfigClient {
  /// [apiBase] and [tokenUri] are Google's own addresses unless a test points
  /// them at a fake server. They never come from a key file.
  RemoteConfigClient({
    required this.keysDir,
    Uri? apiBase,
    Uri? tokenUri,
    this.timeout = const Duration(seconds: 20),
  }) : _apiBase = apiBase ?? Uri.https('firebaseremoteconfig.googleapis.com'),
       _tokenUri = tokenUri ?? Uri.https('oauth2.googleapis.com', 'token');

  final Directory keysDir;

  /// Longest wait for each request to Google.
  final Duration timeout;
  final Uri _apiBase;
  final Uri _tokenUri;

  /// When each file that [listKeys] skipped was last changed.
  final _skipped = <String, DateTime>{};

  List<FirebaseKeyInfo> listKeys() {
    final keys = <FirebaseKeyInfo>[];
    for (final MapEntry(key: name, value: file) in _keyFiles().entries) {
      final key = _readKey(file);
      if (key == null) {
        _logSkipped(file.path);
        continue;
      }
      keys.add(FirebaseKeyInfo(name: name, projectId: key.projectId!));
    }
    return keys..sort((a, b) => a.name.compareTo(b.name));
  }

  /// Once per change, because the dashboard lists the keys often.
  void _logSkipped(String path) {
    final changed = FileStat.statSync(path).changed;
    if (_skipped[path] == changed) return;
    _skipped[path] = changed;
    stderr.writeln(
      'Skipped the Firebase key file $path: it cannot be read, or it is not a '
      'service account key.',
    );
  }

  /// Fetches the template, changes only [parameter], asks Google to validate
  /// the result, and reports the change without saving it.
  Future<RemoteConfigPreview> preview({
    required String keyName,
    required String parameter,
    required String value,
  }) => _connect(keyName, (google) async {
    final current = await google.fetch();
    final change = changeParameter(current.text, parameter, value);
    await google.send(change.text, current.etag, validateOnly: true);
    return RemoteConfigPreview(
      etag: current.etag,
      parameterExists: change.parameterExists,
      group: change.group,
      before: change.before,
      after: value,
      conditions: change.conditions,
      totalChars: change.totalChars,
      limitChars: maxTotalValueChars,
    );
  });

  /// Saves the change if the template still has [etag]. Returns the new
  /// template version number.
  Future<String> push({
    required String keyName,
    required String parameter,
    required String value,
    required String etag,
  }) => _connect(keyName, (google) async {
    final current = await google.fetch();
    if (current.etag != etag) throw _remoteChanged;
    final change = changeParameter(current.text, parameter, value);
    final saved = await google.send(
      change.text,
      current.etag,
      validateOnly: false,
    );
    if (_tryDecode(saved) case {
      'version': {'versionNumber': final Object version},
    }) {
      return '$version';
    }
    throw _notConfirmed;
  });

  /// Nothing to release: connections end with the call that opened them.
  void close() {}

  Future<T> _connect<T>(
    String keyName,
    Future<T> Function(_Template) run,
  ) async {
    final file = _keyFiles()[keyName];
    if (file == null) {
      throw const RemoteConfigException(
        'key_not_found',
        'The service account key is not in the keys folder any more. Put the '
            'file back, or choose another key.',
      );
    }
    final key = _readKey(file);
    if (key == null) {
      throw const RemoteConfigException(
        'key_invalid',
        'The key file cannot be read, or it is not a service account key. '
            'Download a new JSON key from the Google Cloud console.',
      );
    }
    final client = _BoundedClient(timeout);
    try {
      final token = await _logIn(key, client);
      final uri = _apiBase.replace(
        pathSegments: ['v1', 'projects', key.projectId!, 'remoteConfig'],
      );
      return await run(_Template(client, uri, token, timeout));
    } finally {
      client.close();
    }
  }

  /// Key files by name. A name is only ever looked up here, never turned into
  /// a path, and a link is followed only while it stays inside the folder.
  Map<String, File> _keyFiles() {
    final files = <String, File>{};
    try {
      final root = keysDir.resolveSymbolicLinksSync();
      for (final entry in keysDir.listSync(followLinks: false)) {
        final name = p.basename(entry.path);
        if (name.startsWith('.') || !name.endsWith('.json')) continue;
        final String target;
        try {
          target = entry.resolveSymbolicLinksSync();
        } on FileSystemException {
          continue;
        }
        if (p.isWithin(root, target) && FileSystemEntity.isFileSync(target)) {
          files[name.substring(0, name.length - 5)] = File(target);
        }
      }
    } on FileSystemException {
      return const {};
    }
    return files;
  }

  /// Null when [file] is not a usable key. The reason is dropped on purpose:
  /// the errors thrown here can quote the private key.
  ServiceAccountCredentials? _readKey(File file) {
    try {
      if (file.lengthSync() > _maxKeyFileBytes) return null;
      if (jsonDecode(file.readAsStringSync())
          case {
            'type': 'service_account',
            'project_id': final String projectId,
            'client_email': final String email,
            'private_key': final String privateKey,
          }
          when _projectIdPattern.hasMatch(projectId)) {
        // Not `fromJson`: it would send the login to the `token_uri` written
        // in the file.
        return ServiceAccountCredentials(
          email,
          ClientId(''),
          privateKey,
          projectId: projectId,
          tokenUri: _tokenUri,
        );
      }
    } on Object {
      return null;
    }
    return null;
  }

  Future<String> _logIn(
    ServiceAccountCredentials key,
    http.Client client,
  ) async {
    try {
      final login = await obtainAccessCredentialsViaServiceAccount(key, [
        _scope,
      ], client).timeout(timeout);
      return login.accessToken.data;
    } on ServerRequestFailedException catch (error) {
      if (const [400, 401, 403].contains(error.statusCode)) {
        throw const RemoteConfigException(
          'auth_failed',
          'Google did not accept the service account key. It may have been '
              "deleted or turned off, or this server's clock is wrong. Check "
              'the clock, or create a new key.',
        );
      }
      throw _unreachable;
    } on Object {
      throw _unreachable;
    }
  }
}

const _remoteChanged = RemoteConfigException(
  'remote_changed',
  'Remote Config was changed by someone else in the meantime, so nothing was '
      'saved. Open the preview again to see how it looks now.',
);

const _notConfirmed = RemoteConfigException(
  'unreachable',
  'Google did not confirm the change, so it may or may not have been saved. '
      'Open the preview again to see whether it went through.',
);

const _unreachable = RemoteConfigException(
  'unreachable',
  'Google could not be reached or did not answer properly, so nothing was '
      'changed. Check that this server can open oauth2.googleapis.com and '
      'firebaseremoteconfig.googleapis.com, then try again.',
);

/// The Remote Config template of one project, for the length of one call.
class _Template {
  _Template(this._client, this._uri, this._token, this._timeout);

  final http.Client _client;
  final Uri _uri;
  final String _token;
  final Duration _timeout;

  Future<({String text, String etag})> fetch() async {
    final response = await _request('GET', _uri, onNoAnswer: _unreachable);
    final etag = response.headers['etag'] ?? '';
    // `If-Match: *` would overwrite whatever is there.
    if (etag.isEmpty || etag == '*') throw _unreachable;
    return (text: _decodeText(response) ?? '', etag: etag);
  }

  /// Never repeated on failure: a lost answer can mean the change was saved.
  Future<String> send(
    String text,
    String etag, {
    required bool validateOnly,
  }) async {
    final response = await _request(
      'PUT',
      validateOnly
          ? _uri.replace(queryParameters: {'validateOnly': 'true'})
          : _uri,
      etag: etag,
      text: text,
      onNoAnswer: validateOnly ? _unreachable : _notConfirmed,
    );
    return _decodeText(response) ?? '';
  }

  Future<http.Response> _request(
    String method,
    Uri uri, {
    required RemoteConfigException onNoAnswer,
    String? etag,
    String? text,
  }) async {
    final http.Response response;
    try {
      final request = http.Request(method, uri);
      request.headers.addAll({
        'authorization': 'Bearer $_token',
        // Without it Google may leave the ETag out:
        // https://firebase.google.com/docs/remote-config/automate-rc
        'accept-encoding': 'gzip',
        'if-match': ?etag,
      });
      if (text != null) {
        request.headers['content-type'] = 'application/json; charset=utf-8';
        request.bodyBytes = utf8.encode(text);
      }
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
    } on Object {
      throw onNoAnswer;
    }
    if (response.statusCode == 200) return response;
    throw _explain(response, onNoAnswer);
  }

  RemoteConfigException _explain(
    http.Response response,
    RemoteConfigException onNoAnswer,
  ) {
    var status = '';
    var message = '';
    if (_tryDecode(_decodeText(response)) case {
      'error': final Map<String, dynamic> error,
    }) {
      status = '${error['status'] ?? ''}';
      message = '${error['message'] ?? ''}'
          .replaceAll(_token, '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (message.length > 500) message = '${message.substring(0, 500)}...';
    }
    switch (response.statusCode) {
      // Google documents a version mismatch as 400, not only as 409.
      case 409 || 412:
      case 400
          when status == 'FAILED_PRECONDITION' ||
              status == 'ABORTED' ||
              message.contains(
                RegExp('version.?mismatch', caseSensitive: false),
              ):
        return _remoteChanged;
      case 400:
        return RemoteConfigException(
          'rejected',
          message.isEmpty
              ? 'Firebase refused the change and gave no reason.'
              : 'Firebase refused the change: $message',
        );
      case 401:
        return const RemoteConfigException(
          'auth_failed',
          'Google did not accept the login. Check that the Firebase Remote '
              'Config API is turned on for the project in the Google Cloud '
              'console, then try again.',
        );
      case 403:
        return const RemoteConfigException(
          'auth_failed',
          'Google refused access. Give the service account the "Firebase '
              'Remote Config Admin" role, and check that the Firebase Remote '
              'Config API is turned on for the project.',
        );
      case 404:
        return const RemoteConfigException(
          'rejected',
          'Google does not know the project named in the key file. Check that '
              'the project still exists and uses Firebase.',
        );
      case 413:
        return const RemoteConfigException(
          'too_large',
          'Google says the Remote Config template is too large. Remove old '
              'messages or other parameters first.',
        );
      case 429:
        return const RemoteConfigException(
          'unreachable',
          'Google is limiting requests for this project, so nothing was '
              'changed. Wait a few minutes, then try again.',
        );
      default:
        return onNoAnswer;
    }
  }
}

String? _decodeText(http.Response response) {
  try {
    return utf8.decode(response.bodyBytes);
  } on FormatException {
    return null;
  }
}

Object? _tryDecode(String? text) {
  try {
    return jsonDecode(text ?? '');
  } on FormatException {
    return null;
  }
}

/// Refuses redirects, so a login never leaves Google, and answers too large
/// to hold in memory.
class _BoundedClient extends http.BaseClient {
  _BoundedClient(Duration timeout)
    : _inner = IOClient(HttpClient()..connectionTimeout = timeout);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request..followRedirects = false);
    var size = 0;
    return http.StreamedResponse(
      response.stream.map((chunk) {
        size += chunk.length;
        if (size > _maxAnswerBytes) {
          throw http.ClientException('Answer too large.');
        }
        return chunk;
      }),
      response.statusCode,
      headers: response.headers,
    );
  }

  @override
  void close() => _inner.close();
}
