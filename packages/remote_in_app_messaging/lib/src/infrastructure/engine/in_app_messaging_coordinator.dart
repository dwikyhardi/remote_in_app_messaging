import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../domain/entities/iam_cta.dart';
import '../../domain/entities/iam_enums.dart';
import '../../domain/entities/iam_message_state.dart';
import '../../domain/entities/iam_trigger_context.dart';
import '../../domain/entities/in_app_message.dart';
import '../../domain/iam_host_bindings.dart';
import '../../presentation/renderers/bottom_sheet_iam_renderer.dart';
import '../../presentation/renderers/fullscreen_iam_renderer.dart';
import '../../presentation/renderers/iam_renderer.dart';
import '../../presentation/renderers/image_only_modal_iam_renderer.dart';
import '../../presentation/renderers/modal_iam_renderer.dart';
import '../state/iam_state_store.dart';
import 'iam_analytics_mapper.dart';
import 'iam_cta_dispatcher.dart';
import 'iam_message_repository.dart';
import 'in_app_messaging_engine.dart';

/// Orchestrates evaluation → render → analytics → persistence for a single
/// trigger tick. Only one message is ever on screen at a time.
///
/// Responsibilities are split across collaborators (SRP):
/// - [IamMessageRepository] — JSON load + parse + cache.
/// - [InAppMessagingEngine] — eligibility evaluation + variant selection.
/// - [IamCtaDispatcher] — action map for `close` / `deepLink` / `externalUrl`.
/// - [IamAnalyticsMapper] — analytics parameter shaping.
class InAppMessagingCoordinator {
  InAppMessagingCoordinator({
    required IamHostBindings bindings,
    required InAppMessagingEngine engine,
    required IamStateStore store,
    Map<IamLayout, IamRenderer>? renderers,
    IamMessageRepository? repository,
    IamCtaDispatcher? ctaDispatcher,
    IamAnalyticsMapper? analyticsMapper,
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
       _repository = repository ?? IamMessageRepository(bindings: bindings),
       _ctaDispatcher = ctaDispatcher ?? IamCtaDispatcher(bindings: bindings),
       _analyticsMapper = analyticsMapper ?? const IamAnalyticsMapper();

  final IamHostBindings _bindings;
  final InAppMessagingEngine _engine;
  final IamStateStore _store;
  final Map<IamLayout, IamRenderer> _renderers;
  final IamMessageRepository _repository;
  final IamCtaDispatcher _ctaDispatcher;
  final IamAnalyticsMapper _analyticsMapper;

  /// The navigator that shows a message now. A navigator that is gone took its
  /// message with it.
  BuildContext? _shownOn;

  bool get _showing => _shownOn?.mounted ?? false;

  /// The ids of the messages that wait for their `delayMs`.
  final Set<String> _waiting = <String>{};

  /// Public entry point. Safe to call repeatedly; no-op while a message is on
  /// screen or when the global kill-switch is off.
  ///
  /// Completes when the message is closed and its button is handled.
  Future<void> onTrigger(IamTriggerContext ctx) async {
    if (_showing) return;
    if (!_bindings.isEnabled()) return;

    try {
      final eligible = await _evaluate(await _loadMessages(), ctx);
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
      await _present(eligible, ctx);
    } catch (e, st) {
      _bindings.logError(e, st, 'InAppMessagingCoordinator.onTrigger');
    }
  }

  Future<List<InAppMessage>> _loadMessages() => _repository.load();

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

  Future<void> _present(
    EligibleMessage eligible,
    IamTriggerContext ctx,
  ) async {
    // No `await` between this check and taking the place on screen.
    if (_showing) return;

    final renderer = _renderers[eligible.message.layout];
    if (renderer == null) {
      _bindings.logInfo(
        'IAM skipped: no renderer for layout',
        data: <String, Object?>{'layout': eligible.message.layout.name},
      );
      return;
    }

    final context = _bindings.navigatorKey.currentContext;
    if (context == null) {
      _bindings.logInfo('IAM deferred: navigator context not ready');
      return;
    }

    final IamRenderResult? result;
    // Dialogs open on the root navigator, sheets and pages on the nearest one.
    final layout = eligible.message.layout;
    final Object owner = _shownOn = Navigator.of(
      context,
      rootNavigator:
          layout == IamLayout.modal || layout == IamLayout.imageOnlyModal,
    ).context;
    try {
      result = await _show(eligible, ctx, renderer, context);
    } finally {
      // Before any host code runs below: it can take long, and it can open a
      // page that has a message of its own.
      if (identical(_shownOn, owner)) _shownOn = null;
    }

    if (result == null || result.closedByApp) return;
    if (_tappedCta(result) case final cta?) {
      await _handleCta(eligible, ctx, cta);
    } else {
      _bindings.trackEvent(
        'iam_dismissed',
        _analyticsMapper.baseParams(eligible, ctx),
      );
    }
  }

  static IamCta? _tappedCta(IamRenderResult result) =>
      result.outcome == IamRenderOutcome.ctaTapped ? result.cta : null;

  /// Shows the message and stores what happened to it. Returns `null` when it
  /// did not show.
  Future<IamRenderResult?> _show(
    EligibleMessage eligible,
    IamTriggerContext ctx,
    IamRenderer renderer,
    BuildContext context,
  ) async {
    // Another trigger may have shown this message since it was chosen.
    if (await _evaluate([eligible.message], ctx) == null) return null;

    // Record impression + track `iam_message_shown` BEFORE awaiting display
    // so dismiss analytics reflect the same session.
    await _recordImpression(eligible);
    _bindings.trackEvent(
      'iam_message_shown',
      _analyticsMapper.baseParams(eligible, ctx),
    );

    if (!context.mounted) {
      _bindings.logInfo('IAM deferred: navigator context not mounted');
      return null;
    }

    final result = await renderer.show(
      context: context,
      content: eligible.variant.content,
      showCloseButton: eligible.message.showCloseButton,
    );
    if (!result.closedByApp &&
        _tappedCta(result) == null &&
        eligible.message.frequency.dismissBehavior ==
            IamDismissBehavior.doNotShowAgain) {
      await _store.mutate(
        eligible.message.id,
        (IamMessageState s) => s.copyWith(dismissed: true),
      );
    }
    return result;
  }

  Future<void> _recordImpression(EligibleMessage eligible) async {
    await _store.mutate(eligible.message.id, (IamMessageState s) {
      return s.copyWith(
        impressions: s.impressions + 1,
        lastShownAt: DateTime.now(),
        stickyVariantIndex: s.stickyVariantIndex ?? eligible.variantIndex,
      );
    });
  }

  Future<void> _handleCta(
    EligibleMessage eligible,
    IamTriggerContext ctx,
    IamCta cta,
  ) async {
    final params = _analyticsMapper.baseParams(eligible, ctx)
      ..addAll(<String, dynamic>{
        'cta_label': cta.label,
        'action': cta.action.name,
        if (cta.url != null) 'url': cta.url,
      });
    _bindings.trackEvent('iam_cta_clicked', params);

    await _store.mutate(
      eligible.message.id,
      (IamMessageState s) => s.copyWith(ctaClicked: true),
    );

    final outcome = await _ctaDispatcher.dispatch(
      IamCtaActionParams(cta: cta),
    );
    if (outcome == IamCtaResult.invalidPath) {
      _bindings.trackEvent('iam_cta_invalid_path', params);
    }
  }
}
