import 'package:flutter/widgets.dart';

import 'iam_renderer.dart';

/// Shows a message in a route and tells whether the user or the app closed it.
///
/// [open] opens the route, with the message inside the widget that `watch`
/// returns.
Future<IamRenderResult> showMessageRoute(
  Future<IamRenderResult?> Function(Widget Function(Widget message) watch) open,
) async {
  var draggedAway = false;
  final result = await open(
    (message) => _RouteWatcher(
      onDrag: (away) => draggedAway = away,
      child: message,
    ),
  );
  if (result != null) return result;
  return draggedAway
      ? const IamRenderResult.dismissed()
      : const IamRenderResult.closedByApp();
}

/// Without this, a route closes with `null` both for the user and for the app.
class _RouteWatcher extends StatefulWidget {
  const _RouteWatcher({required this.onDrag, required this.child});

  final ValueChanged<bool> onDrag;
  final Widget child;

  @override
  State<_RouteWatcher> createState() => _RouteWatcherState();
}

class _RouteWatcherState extends State<_RouteWatcher> {
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == _route) return;
    _route?.animation?.removeStatusListener(_onStatus);
    _route = route?..animation?.addStatusListener(_onStatus);
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_onStatus);
    super.dispose();
  }

  // A sheet that the user drags away moves out before its route closes. When
  // the app closes the route, it is no longer current once the sheet moves.
  void _onStatus(AnimationStatus status) {
    if (_route!.isCurrent) widget.onDrag(!status.isForwardOrCompleted);
  }

  // Back and a tap outside ask before they close, the app does not.
  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        Navigator.of(context).pop(const IamRenderResult.dismissed());
      }
    },
    child: widget.child,
  );
}
