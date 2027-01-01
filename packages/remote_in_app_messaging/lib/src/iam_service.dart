import 'domain/entities/iam_trigger_context.dart';
import 'domain/iam_host_bindings.dart';
import 'infrastructure/engine/in_app_messaging_coordinator.dart';
import 'infrastructure/engine/in_app_messaging_engine.dart';
import 'infrastructure/state/default_iam_state_store.dart';
import 'infrastructure/state/iam_state_store.dart';

/// Thin host-facing facade over the IAM coordinator. Use [IamService.init] in
/// app bootstrap, then dispatch triggers from the host wiring via
/// [onAppLaunch], [onRoute], and [onEvent].
class IamService {
  /// Initializes the service with host [bindings].
  ///
  /// What users did with each message is saved on the device. Pass a [store] to
  /// save it elsewhere, or an [InMemoryIamStateStore] to forget it when the app
  /// restarts, for example in tests.
  ///
  /// Subsequent calls replace the singleton and [dispose] the previous
  /// instance.
  factory IamService.init(
    IamHostBindings bindings, {
    IamStateStore? store,
  }) {
    _instance?.dispose();
    final actualStore =
        store ??
        DefaultIamStateStore(
          logError: (error, [stackTrace, context]) =>
              bindings.logError(error, stackTrace, context),
        );
    final engine = InAppMessagingEngine(
      stateStore: actualStore,
      logInfo: (String message) => bindings.logInfo(message),
    );
    final coordinator = InAppMessagingCoordinator(
      bindings: bindings,
      engine: engine,
      store: actualStore,
    );
    final service = IamService._(coordinator);
    _instance = service;
    return service;
  }
  IamService._(this._coordinator);

  final InAppMessagingCoordinator _coordinator;

  static IamService? _instance;

  /// Returns the singleton previously created with [IamService.init],
  /// or `null` if the service has not been initialized yet.
  /// Host integration code should treat a `null` return as a no-op.
  static IamService? get instance => _instance;

  /// Fires a launch-trigger tick. Typically called after the user is logged in
  /// and the navigator is ready.
  ///
  /// Like the other triggers, it completes when the message is closed and its
  /// button is handled. Do not await it in startup code.
  Future<void> onAppLaunch() =>
      _coordinator.onTrigger(const IamTriggerContext.launch());

  /// Fires a route-trigger tick for the given [path].
  Future<void> onRoute(String path) =>
      _coordinator.onTrigger(IamTriggerContext.route(path));

  /// Fires an event-trigger tick for the given [name] with optional [params].
  Future<void> onEvent(String name, [Map<String, dynamic>? params]) {
    return _coordinator.onTrigger(
      IamTriggerContext.event(
        name,
        params: params ?? const <String, dynamic>{},
      ),
    );
  }

  /// Invalidates the internal parsed-messages cache (e.g., after Remote Config
  /// activation).
  void invalidateCache() => _coordinator.invalidateCache();

  /// Clears all persisted per-message state (impressions, sticky variants,
  /// dismissals). Primarily intended for developer tooling and logout flows,
  /// where callers want in-app messages to re-qualify as if seen for the
  /// first time. Also invalidates the parsed-messages cache.
  Future<void> resetState() => _coordinator.resetState();

  /// Releases the singleton and stops this instance: a message that still waits
  /// does not show, and later triggers do nothing. A message on screen stays.
  /// Useful in tests and on logout.
  void dispose() {
    _coordinator.dispose();
    if (identical(_instance, this)) _instance = null;
  }
}
