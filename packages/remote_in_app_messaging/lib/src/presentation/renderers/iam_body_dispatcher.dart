import 'package:flutter/widgets.dart';

import '../../domain/entities/iam_content.dart';
import '../widgets/iam_body.dart';
import '../widgets/iam_style_ext.dart';
import 'iam_renderer.dart';

/// Internal helper shared by `ModalIamRenderer`, `BottomSheetIamRenderer`,
/// and `FullscreenIamRenderer`.
///
/// The 3 standard renderers all forward the same `IamContent` to [IamBody]
/// with identical pop-to-result callbacks for primary CTA, secondary CTA, and
/// close. This helper centralizes that wiring so each renderer collapses to
/// just its surface-specific framing (dialog / sheet / route).
///
/// {@template iam_body_dispatcher.crossAxisAlignment}
/// [crossAxisAlignment] / [fullscreen] map to the corresponding [IamBody]
/// arguments verbatim.
/// {@endtemplate}
///
/// [showCloseButton] `false` hides the close button; `true` leaves the choice
/// to `content.style.showCloseButton`.
///
/// Set [surfacePaintsBackground] when the surface already shows
/// `content.style.backgroundColor`, so a see-through color is not painted
/// twice.
IamBody buildDispatchedIamBody(
  BuildContext context,
  IamContent content, {
  bool showCloseButton = true,
  CrossAxisAlignment? crossAxisAlignment,
  bool fullscreen = false,
  bool surfacePaintsBackground = false,
}) {
  return IamBody(
    content: content,
    showCloseButton: showCloseButton ? null : false,
    crossAxisAlignment: crossAxisAlignment,
    fullscreen: fullscreen,
    decoration: surfacePaintsBackground ? const BoxDecoration() : null,
    onPrimaryCta: () =>
        Navigator.of(context).pop(IamRenderResult.cta(content.primaryCta)),
    onSecondaryCta: () =>
        Navigator.of(context).pop(IamRenderResult.cta(content.secondaryCta)),
    onClose: () =>
        Navigator.of(context).pop(const IamRenderResult.dismissed()),
  );
}

/// `content.style.backgroundColor` for a surface that is larger than the body,
/// such as a sheet with a drag handle or a screen with a notch.
///
/// A see-through color is laid over [surface], the color the theme would use.
/// Returns `null` without a color, which keeps the theme's.
Color? surfaceBackground(IamContent content, Color surface) {
  final color = parseIamColor(content.style?.backgroundColor);
  return color == null ? null : Color.alphaBlend(color, surface);
}

/// Collapses a nullable [IamRenderResult] (returned by `showDialog`,
/// `showModalBottomSheet`, or `Navigator.push`) into a non-null result by
/// treating `null` as a dismiss outcome.
IamRenderResult resolveResult(IamRenderResult? result) =>
    result ?? const IamRenderResult.dismissed();
