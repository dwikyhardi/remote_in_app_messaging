// ignore_for_file: one_member_abstracts

import 'package:flutter/widgets.dart';

import '../../domain/entities/iam_content.dart';
import '../../domain/entities/iam_cta.dart';

/// Outcome of showing an IAM surface.
enum IamRenderOutcome {
  /// The message closed without a tap on a CTA: the × button, a tap outside, a
  /// swipe or back. Also when [IamRenderResult.closedByApp] is true.
  dismissed,

  /// User tapped the primary or secondary CTA (the coordinator handles the
  /// action). The tapped CTA is carried via [IamRenderResult.cta].
  ctaTapped,
}

class IamRenderResult {
  const IamRenderResult({
    required this.outcome,
    this.cta,
    this.closedByApp = false,
  });

  const IamRenderResult.dismissed()
    : outcome = IamRenderOutcome.dismissed,
      cta = null,
      closedByApp = false;

  /// The app closed the message, for example by replacing the page under it.
  const IamRenderResult.closedByApp()
    : outcome = IamRenderOutcome.dismissed,
      cta = null,
      closedByApp = true;

  const IamRenderResult.cta(this.cta)
    : outcome = IamRenderOutcome.ctaTapped,
      closedByApp = false;

  final IamRenderOutcome outcome;
  final IamCta? cta;

  /// Whether the message went away without an action of the user. The
  /// coordinator then does not count it as dismissed.
  final bool closedByApp;
}

/// Contract every IAM renderer (modal / bottom sheet / fullscreen) satisfies.
///
/// Implementations are responsible only for **presentation** — they do not
/// perform analytics, persistence, or CTA dispatch. The coordinator awaits the
/// future and acts on the returned [IamRenderResult].
abstract class IamRenderer {
  /// Shows [content] and completes once it is closed.
  ///
  /// [showCloseButton] is the setting of the whole message. `false` hides the
  /// close button; `true` still lets `content.style.showCloseButton` hide it
  /// for one variant.
  Future<IamRenderResult> show({
    required BuildContext context,
    required IamContent content,
    bool showCloseButton = true,
  });
}
