import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/entities/iam_content.dart';
import 'iam_body_dispatcher.dart';
import 'iam_message_route.dart';
import 'iam_renderer.dart';

/// Renders an [IamContent] as a modal bottom sheet card.
class BottomSheetIamRenderer implements IamRenderer {
  const BottomSheetIamRenderer();

  @override
  Future<IamRenderResult> show({
    required BuildContext context,
    required IamContent content,
    bool showCloseButton = true,
    bool isScrollControlled = true,
    bool isDismissible = true,
    bool showDragHandle = true,
  }) {
    final theme = Theme.of(context);
    final sheetTheme = theme.bottomSheetTheme;
    return showMessageRoute(
      (watch) => showModalBottomSheet<IamRenderResult>(
        context: context,
        isScrollControlled: isScrollControlled,
        isDismissible: isDismissible,
        useSafeArea: true,
        // See [_DragHandle].
        showDragHandle: false,
        backgroundColor: surfaceBackground(
          content,
          sheetTheme.modalBackgroundColor ??
              sheetTheme.backgroundColor ??
              theme.colorScheme.surfaceContainerLow,
        ),
        builder: (BuildContext ctx) {
          final body = SafeArea(
            child: buildDispatchedIamBody(
              ctx,
              content,
              showCloseButton: showCloseButton,
              surfacePaintsBackground: true,
            ),
          );
          return watch(
            !showDragHandle
                ? body
                : Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      const _DragHandle(),
                      Padding(
                        padding: const EdgeInsets.only(
                          top: kMinInteractiveDimension,
                        ),
                        child: body,
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

/// Looks like the handle of [showModalBottomSheet]. A tap of a screen reader on
/// that one closes the sheet in the same way as the app does.
class _DragHandle extends StatelessWidget {
  const _DragHandle();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = theme.bottomSheetTheme.dragHandleSize ?? const Size(32, 4);
    return Semantics(
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      container: true,
      button: true,
      onTap: () => Navigator.of(context).pop(const IamRenderResult.dismissed()),
      child: SizedBox(
        width: math.max(size.width, kMinInteractiveDimension),
        height: math.max(size.height, kMinInteractiveDimension),
        child: Center(
          child: Container(
            width: size.width,
            height: size.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size.height / 2),
              color:
                  WidgetStateProperty.resolveAs<Color?>(
                    theme.bottomSheetTheme.dragHandleColor,
                    const {},
                  ) ??
                  theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
