import '../../domain/entities/iam_message_state.dart';
// path_provider does not support the web.
import 'default_folder_web.dart' if (dart.library.io) 'default_folder_io.dart';
import 'hive_iam_state_store.dart';
import 'iam_state_store.dart';

/// The store of `IamService.init` when the app passes none. Saves on the
/// device, without any setup by the app.
///
/// `IamService.init` cannot wait, so the file is opened at the first trigger.
/// When that fails, the state lasts until the app restarts.
class DefaultIamStateStore implements IamStateStore {
  DefaultIamStateStore({required HiveIamStoreErrorLogger logError})
    : _logError = logError;

  final HiveIamStoreErrorLogger _logError;

  late final Future<void> _opened = _open();
  IamStateStore _store = InMemoryIamStateStore();

  Future<void> _open() async {
    try {
      _store = await HiveIamStateStore.open(
        path: await defaultStateFolder(),
        logError: _logError,
      );
    } catch (e, st) {
      try {
        _logError(e, st, 'IamService: nothing is saved until the next start');
      } catch (_) {
        // A broken logger must not hold back the messages.
      }
    }
  }

  /// Needed before [read], which cannot wait.
  Future<void> ensureOpen() async {
    await _opened;
    if (_store case final HiveIamStateStore store) await store.ensureOpen();
  }

  @override
  IamMessageState? read(String messageId) => _store.read(messageId);

  @override
  Future<void> write(String messageId, IamMessageState state) async {
    await _opened;
    await _store.write(messageId, state);
  }

  @override
  Future<IamMessageState> mutate(
    String messageId,
    IamMessageState Function(IamMessageState current) update,
  ) async {
    await _opened;
    return _store.mutate(messageId, update);
  }

  @override
  Future<void> clear() async {
    await _opened;
    await _store.clear();
  }
}
