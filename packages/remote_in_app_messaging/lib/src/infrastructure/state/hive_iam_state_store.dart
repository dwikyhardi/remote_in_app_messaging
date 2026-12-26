import 'dart:convert';

import 'package:hive_ce/hive.dart';

import '../../domain/entities/iam_message_state.dart';
import '../../domain/iam_host_bindings.dart';
import '../parser/in_app_messages_parser.dart';
import '../util/stable_hash.dart';
import 'iam_state_store.dart';

const String defaultIamStateBoxName = 'iam_state';

typedef HiveIamStoreErrorLogger = IamErrorLogger;

/// Hive-backed implementation of [IamStateStore].
///
/// Stores each [IamMessageState] as its JSON map (via `toJson()` / `fromJson`).
/// This avoids the need to register a dedicated `TypeAdapter` for the freezed
/// model and keeps the on-disk format self-describing and forward-compatible.
///
/// Most apps open it during bootstrap, after `Hive.init(...)`:
///
/// ```dart
/// final store = await HiveIamStateStore.open();
/// ```
///
/// The store keeps working when the app closes or deletes its Hive boxes, for
/// example on logout: the next message opens the box again.
class HiveIamStateStore implements IamStateStore {
  /// Uses a box the app opened itself, for example with a cipher or in a folder
  /// of its own.
  ///
  /// When that box is closed, the store waits until the app has opened a box
  /// with the same name again, or calls [reopen] when it is given:
  ///
  /// ```dart
  /// Future<Box<Map>> open() =>
  ///     Hive.openBox<Map>('iam_state', encryptionCipher: cipher);
  /// final store = HiveIamStateStore(await open(), reopen: open);
  /// ```
  HiveIamStateStore(
    this._box, {
    HiveIamStoreErrorLogger? logError,
    Future<Box<dynamic>> Function()? reopen,
  }) : _logError = logError,
       _reopen = reopen;

  /// Convenience ctor that wires the logger from a full [IamHostBindings].
  HiveIamStateStore.fromBindings(Box<dynamic> box, IamHostBindings bindings)
    : this(box, logError: bindings.logError);

  Box<dynamic> _box;
  final HiveIamStoreErrorLogger? _logError;
  final Future<Box<dynamic>> Function()? _reopen;

  /// The boxes that [open] opened. Only those can be opened again the same way.
  static final Expando<bool> _openedHere = Expando<bool>();

  /// Convenience factory: opens (or reuses) the Hive box with [boxName] and
  /// returns a ready-to-use store. The host is responsible for calling
  /// `Hive.init(...)` / `Hive.initFlutter(...)` before invoking this.
  static Future<HiveIamStateStore> open({
    String boxName = defaultIamStateBoxName,
    HiveIamStoreErrorLogger? logError,
  }) async {
    Future<Box<dynamic>> openBox() async {
      final box = await Hive.openBox<dynamic>(boxName);
      _openedHere[box] = true;
      return box;
    }

    final box = _openBoxNamed(boxName) ?? await openBox();
    return HiveIamStateStore(
      box,
      logError: logError,
      reopen: _openedHere[box] ?? false ? openBox : null,
    );
  }

  static Box<dynamic>? _openBoxNamed(String name) {
    if (!Hive.isBoxOpen(name)) return null;
    try {
      return Hive.box<dynamic>(name);
    } catch (_) {
      // Hive only hands out a box as the type it was opened with.
      return Hive.box<Map<dynamic, dynamic>>(name);
    }
  }

  /// Makes [read] work again after the app closed or deleted the box.
  Future<void> ensureOpen() async {
    if (_box.isOpen) return;
    final name = _box.name;
    final open = _openBoxNamed(name);
    if (open == null && _reopen == null) {
      throw HiveError(
        'The box "$name" was closed. Open it again, or pass `reopen` to '
        'HiveIamStateStore.',
      );
    }
    _box = open ?? await _reopen!();
  }

  @override
  IamMessageState? read(String messageId) {
    // Browsers keep long keys, so 0.3.0 may have saved this one under its id.
    final Object? raw = _box.get(_key(messageId)) ?? _box.get(messageId);
    if (raw is Map) {
      try {
        return IamMessageState.fromJson(Map<String, dynamic>.from(raw));
      } catch (e, st) {
        _report(e, st, 'HiveIamStateStore.read: corrupted entry "$messageId"');
        return null;
      }
    }
    return null;
  }

  @override
  Future<void> write(String messageId, IamMessageState state) async {
    await ensureOpen();
    await _box.put(_key(messageId), state.toJson());
  }

  @override
  Future<IamMessageState> mutate(
    String messageId,
    IamMessageState Function(IamMessageState current) update,
  ) async {
    await ensureOpen();
    // No `await` between the read and the put: the box holds the new value as
    // soon as `put` is called, so two changes at once are both kept.
    final current = read(messageId) ?? const IamMessageState();
    final next = update(current);
    await _box.put(_key(messageId), next.toJson());
    return next;
  }

  @override
  Future<void> delete(String messageId) async {
    await ensureOpen();
    await _box.deleteAll(<String>{_key(messageId), messageId});
  }

  @override
  Future<void> clear() async {
    await ensureOpen();
    await _box.clear();
  }

  /// Hive stores the length of a key in one byte. In a release build a longer
  /// key makes the whole box unreadable at the next start.
  static String _key(String messageId) => utf8.encode(messageId).length <= 255
      ? messageId
      : 'long id ${stableHash(messageId)}';

  void _report(Object error, StackTrace? st, String context) {
    final log = _logError;
    if (log == null) return;
    try {
      log(error, st, context);
    } catch (_) {
      // Never let a broken logger bring the store down.
    }
  }
}
