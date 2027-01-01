import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../domain/entities/iam_cta.dart';
import '../../domain/entities/iam_enums.dart';
import '../../domain/entities/iam_message_state.dart';
import '../../domain/entities/iam_trigger_context.dart';
import '../../domain/entities/iam_trigger_context_ext.dart';
import '../../domain/entities/in_app_message.dart';
import '../../domain/iam_host_bindings.dart';
import '../../presentation/renderers/bottom_sheet_iam_renderer.dart';
import '../../presentation/renderers/fullscreen_iam_renderer.dart';
import '../../presentation/renderers/iam_renderer.dart';
import '../../presentation/renderers/image_only_modal_iam_renderer.dart';
import '../../presentation/renderers/modal_iam_renderer.dart';
import '../state/iam_state_store.dart';
import 'iam_cta_dispatcher.dart';
import 'iam_message_repository.dart';
import 'in_app_messaging_engine.dart';

/// Orchestrates evaluation → render → analytics → persistence for a single
/// trigger tick. Only one message is ever on screen at a time.
class InAppMessagingCoordinator {
  InAppMessagingCoordinator({
    required IamHostBindings bindings,
    required InAppMessagingEngine engine,
    required IamStateStore store,
    Map<IamLayout, IamRenderer>? renderers,
  }) : _bindings = bindings,
       _engine = engine,
       _store = store,
       _renderers =
           renderers ??
           const <IamLayout, IamRenderer>{
             IamLayout.modal: ModalIamRenderer(),
             IamLayout.bottomSheet: BottomSheetIamRenderer(),
             IamLayout.fullscreen: FullscreenIamRenderer(),
             IamLayout.imageOnlyModal: ImageOnlyModalIamRenderer(),
           },
       _repository = IamMessageRepository(bindings: bindings),
       _ctaDispatcher = IamCtaDispatcher(bindings: bindings);

  final IamHostBindings _bindings;
  final InAppMessagingEngine _engine;
  final IamStateStore _store;
  final Map<IamLayout, IamRenderer> _renderers;
  final IamMessageRepository _repository;
  final IamCtaDispatcher _ctaDispatcher;

  /// The navigator that shows a message now. A navigator that is gone took its
  /// message with it. Static, because a message can outlive its coordinator.
  static BuildContext? _shownOn;

  static bool get _showing => _shownOn?.mounted ?? false;

  /// Static for the same reason.
  static int _resets = 0;

  bool _disposed = false;
  String? _lastRoute;

  /// The ids of the messages that wait for their `delayMs`.
  final Set<String> _waiting = <String>{};

  /// Public entry point. Safe to call repeatedly; no-op while a message is on
  /// screen or when the global kill-switch is off.
  ///
  /// Completes when the message is closed and its button is handled.
  Future<void> onTrigger(IamTriggerContext ctx) async {
    if (ctx case IamTriggerRoute(:final path)) _lastRoute = path;
    if (_disposed || _showing) return;

    try {
      if (!_bindings.isEnabled()) return;

      final page = ctx is IamTriggerRoute ? _openPage(ctx.path) : null;
      final eligible = await _evaluate(await _repository.load(), ctx);
      if (eligible == null) return;

      // Honor `trigger.delayMs` from Remote Config. Nothing is on screen yet,
      // so other messages may show in the meantime.
      final delayMs = eligible.message.trigger.delayMs;
      if (delayMs > 0) {
        // A second wait would bring the message back after the user closed it.
        if (!_waiting.add(eligible.message.id)) return;
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        _waiting.remove(eligible.message.id);
      }
      // A host that reports only new pages does not report a way back. Without
      // a delay another route says nothing: a host can report two in one go.
      if (ctx is IamTriggerRoute &&
          _openPage(ctx.path) == null &&
          (page?.isActive == false ||
              delayMs > 0 && _lastRoute != ctx.path)) {
        _bindings.logInfo('IAM skipped: the user left ${ctx.path}');
        return;
      }
      await _present(eligible.message, ctx);
    } catch (e, st) {
      _bindings.logError(e, st, 'InAppMessagingCoordinator.onTrigger');
    }
  }

  /// The page on top, when it is named [path]. A host may report other names
  /// than its navigator uses, so `null` says nothing.
  Route<dynamic>? _openPage(String path) {
    Route<dynamic>? top;
    _bindings.navigatorKey.currentState?.popUntil((route) {
      top = route;
      return true;
    });
    return top?.settings.name == path ? top : null;
  }

  Future<EligibleMessage?> _evaluate(
    List<InAppMessage> messages,
    IamTriggerContext ctx,
  ) => _engine.evaluate(
    messages: messages,
    triggerCtx: ctx,
    user: _bindings.currentUser(),
    globallyEnabled: _bindings.isEnabled(),
  );

  /// Forces re-parsing on the next trigger (e.g., Remote Config refresh).
  void invalidateCache() => _repository.invalidate();

  /// Forgets what users did with every message, also with the one on screen.
  Future<void> resetState() async {
    _resets++;
    invalidateCache();
    await _store.clear();
  }

  /// Stops this coordinator. A message on screen stays.
  void dispose() => _disposed = true;

  Future<void> _present(
    InAppMessage message,
    IamTriggerContext ctx,
  ) async {
    // No `await` between this check and taking the place on screen.
    if (_disposed || _showing) return;

    final renderer = _renderers[message.layout];
    if (renderer == null) {
      _bindings.logInfo(
        'IAM skipped: no renderer for layout',
        data: <String, Object?>{'layout': message.layout.name},
      );
      return;
    }

    final context = _bindings.navigatorKey.currentContext;
    if (context == null) {
      _bindings.logInfo('IAM deferred: navigator context not ready');
      return;
    }

    final resets = _resets;
    final (EligibleMessage, IamRenderResult)? shown;
    // Dialogs open on the root navigator, sheets and pages on the nearest one.
    final layout = message.layout;
    final Object owner = _shownOn = Navigator.of(
      context,
      rootNavigator:
          layout == IamLayout.modal || layout == IamLayout.imageOnlyModal,
    ).context;
    try {
      shown = await _show(message, ctx, renderer, context, resets);
    } finally {
      // Before any host code runs below: it can take long, and it can open a
      // page that has a message of its own.
      if (identical(_shownOn, owner)) _shownOn = null;
    }

    if (shown == null) return;
    final (eligible, result) = shown;
    if (result.closedByApp) return;
    if (_tappedCta(result) case final cta?) {
      await _handleCta(eligible, ctx, cta);
    } else {
      _track('iam_dismissed', _baseParams(eligible, ctx));
    }
  }

  static Map<String, dynamic> _baseParams(
    EligibleMessage eligible,
    IamTriggerContext ctx,
  ) => <String, dynamic>{
    'message_id': eligible.message.id,
    'variant_index': eligible.variantIndex,
    'layout': eligible.message.layout.name,
    'trigger_type': ctx.analyticsName,
    'route_or_event': ctx.analyticsTarget,
    'variant_title': eligible.variant.content.title,
  };

  /// A host that fails to track must not stop the message or its button.
  void _track(String name, Map<String, dynamic> params) {
    try {
      _bindings.trackEvent(name, params);
    } catch (e, st) {
      _bindings.logError(e, st, 'InAppMessagingCoordinator.trackEvent');
    }
  }

  static IamCta? _tappedCta(IamRenderResult result) =>
      result.outcome == IamRenderOutcome.ctaTapped ? result.cta : null;

  /// Shows the message and stores what happened to it. Returns `null` when it
  /// did not show.
  Future<(EligibleMessage, IamRenderResult)?> _show(
    InAppMessage message,
    IamTriggerContext ctx,
    IamRenderer renderer,
    BuildContext context,
    int resets,
  ) async {
    // Since it was chosen, another trigger may have shown this message, or
    // another user with another variant may have logged in.
    final eligible = await _evaluate([message], ctx);
    if (eligible == null) return null;

    // Saved before the message shows: one that cannot be counted would come
    // back without end.
    await _countImpression(eligible, 1);
    if (_disposed || !context.mounted) {
      await _countImpression(eligible, -1);
      _bindings.logInfo('IAM skipped: the service or its navigator is gone');
      return null;
    }
    _track('iam_message_shown', _baseParams(eligible, ctx));

    final result = await renderer.show(
      context: context,
      content: eligible.variant.content,
      showCloseButton: eligible.message.showCloseButton,
    );
    // Saved while the message still holds its place, so that no trigger can
    // show it again in between.
    if (resets != _resets || result.closedByApp) return (eligible, result);
    if (_tappedCta(result) != null) {
      try {
        await _store.mutate(
          eligible.message.id,
          (IamMessageState s) => s.copyWith(ctaClicked: true),
        );
      } catch (e, st) {
        // The user still gets the page they asked for.
        _bindings.logError(e, st, 'InAppMessagingCoordinator.onTrigger');
      }
    } else if (eligible.message.frequency.dismissBehavior ==
        IamDismissBehavior.doNotShowAgain) {
      await _store.mutate(
        eligible.message.id,
        (IamMessageState s) => s.copyWith(dismissed: true),
      );
    }
    return (eligible, result);
  }

  Future<void> _countImpression(EligibleMessage eligible, int change) async {
    await _store.mutate(
      eligible.message.id,
      (IamMessageState s) => s.copyWith(
        impressions: max(0, s.impressions + change),
        lastShownAt: DateTime.now(),
      ),
    );
  }

  Future<void> _handleCta(
    EligibleMessage eligible,
    IamTriggerContext ctx,
    IamCta cta,
  ) async {
    final params = _baseParams(eligible, ctx)
      ..addAll(<String, dynamic>{
        'cta_label': cta.label,
        'action': cta.action.name,
        if (cta.url != null) 'url': cta.url,
      });
    _track('iam_cta_clicked', params);

    final outcome = await _ctaDispatcher.dispatch(
      IamCtaActionParams(cta: cta),
    );
    if (outcome == IamCtaResult.invalidPath) {
      _track('iam_cta_invalid_path', params);
    }
  }
}
