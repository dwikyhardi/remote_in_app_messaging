import 'package:material_ui/material_ui.dart';

import '../../domain/entities/iam_content.dart';
import 'iam_body_dispatcher.dart';
import 'iam_message_route.dart';
import 'iam_renderer.dart';

/// Renders an [IamContent] as a centered modal dialog.
class ModalIamRenderer implements IamRenderer {
  const ModalIamRenderer();

  @override
  Future<IamRenderResult> show({
    required BuildContext context,
    required IamContent content,
    bool showCloseButton = true,
    bool barrierDismissible = true,
  }) => showMessageRoute(
    (watch) => showDialog<IamRenderResult>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (BuildContext ctx) => watch(
        Dialog(
          insetPadding: const EdgeInsets.all(24),
          // Keeps a background color or image inside the rounded corners.
          clipBehavior: Clip.antiAlias,
          child: buildDispatchedIamBody(
            ctx,
            content,
            showCloseButton: showCloseButton,
            crossAxisAlignment: CrossAxisAlignment.center,
          ),
        ),
      ),
    ),
  );
}
