import 'package:material_ui/material_ui.dart';

import '../../domain/entities/iam_content.dart';
import '../../domain/iam_address.dart';
import '../widgets/iam_image.dart';
import '../widgets/iam_style_ext.dart';
import 'iam_message_route.dart';
import 'iam_renderer.dart';

/// Renders an [IamContent] as an image-only modal: the image fills the
/// dialog, with a translucent close chip overlaid in the top-right corner.
///
/// When [IamContent.primaryCta] is set, tapping anywhere on the image fires
/// the CTA (returns [IamRenderResult.cta]). Otherwise the image is purely
/// decorative and the user dismisses via the close chip, the barrier, or the
/// system back gesture.
///
/// The dialog closes itself with [IamRenderResult.closedByApp] when the image
/// cannot be loaded, because nothing else is in it.
///
/// Empty / null `content.imageUrl` resolves synchronously to
/// [IamRenderResult.dismissed] without opening a dialog, so the campaign
/// does not keep other messages from showing. `InAppMessagingEngine` skips
/// such a message before it gets here.
class ImageOnlyModalIamRenderer implements IamRenderer {
  const ImageOnlyModalIamRenderer({this.barrierDismissible = true});

  final bool barrierDismissible;

  @override
  Future<IamRenderResult> show({
    required BuildContext context,
    required IamContent content,
    bool showCloseButton = true,
  }) async {
    final imageUrl = usableImageAddress(content.imageUrl);
    if (imageUrl == null) {
      debugPrint(
        '[remote_in_app_messaging] ImageOnlyModalIamRenderer: '
        'empty or refused imageUrl, skipping display',
      );
      return const IamRenderResult.dismissed();
    }

    final style = content.style;
    final fit = style?.imageFit?.toBoxFit() ?? BoxFit.contain;
    final styledHeight = style?.imageHeight;
    final styledWidth = style?.imageWidth;

    return showMessageRoute(
      (watch) => showDialog<IamRenderResult>(
        context: context,
        barrierDismissible: barrierDismissible,
        builder: (BuildContext ctx) {
          final maxImageHeight = MediaQuery.of(ctx).size.height * 0.7;
          final navigator = Navigator.of(ctx);
          final route = ModalRoute.of(ctx)!;
          return watch(
            Dialog(
              insetPadding: const EdgeInsets.all(24),
              backgroundColor: Colors.transparent,
              elevation: 0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxImageHeight),
                      child: Semantics(
                        container: true,
                        label: content.primaryCta?.label,
                        button: content.primaryCta != null,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: content.primaryCta == null
                              ? null
                              : () => Navigator.of(ctx).pop(
                                  IamRenderResult.cta(content.primaryCta),
                                ),
                          child: IamImage(
                            path: imageUrl,
                            fit: fit,
                            height: styledHeight,
                            width: styledWidth,
                            errorBuilder: (_, _, _) {
                              // The image reports its error while it builds.
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (!route.isActive) return;
                                debugPrint(
                                  '[remote_in_app_messaging] '
                                  'ImageOnlyModalIamRenderer: the image cannot '
                                  'be loaded, closing',
                                );
                                // Not pop: another page can be on top.
                                navigator.removeRoute(
                                  route,
                                  const IamRenderResult.closedByApp(),
                                );
                              });
                              return const SizedBox.shrink();
                            },
                          ),
                        ),
                      ),
                    ),
                    if (showCloseButton && (style?.showCloseButton ?? true))
                      Positioned(
                        top: 8,
                        right: 8,
                        child: _CloseChip(
                          onTap: () => Navigator.of(ctx).pop(
                            const IamRenderResult.dismissed(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CloseChip extends StatelessWidget {
  const _CloseChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        icon: const Icon(Icons.close, color: Colors.white),
        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
        splashRadius: 20,
        iconSize: 20,
        onPressed: onTap,
      ),
    );
  }
}
