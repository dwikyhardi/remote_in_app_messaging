import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_panel.dart';

/// Tells [PreviewHost] which raw message and variant to draw.
class PreviewController extends ChangeNotifier {
  Map<String, dynamic>? _message;
  int _variant = 0;
  bool _isOpen = false;
  bool _isPaused = false;
  bool _disposed = false;

  Map<String, dynamic>? get message => _message;
  int get variant => _variant;

  /// On a narrow screen: whether the phone covers the page.
  bool get isOpen => _isOpen;
  set isOpen(bool value) {
    if (value == _isOpen) return;
    _isOpen = value;
    _notify();
  }

  /// Takes the phone away, but keeps its message, while nobody is logged in.
  bool get isPaused => _isPaused;
  set isPaused(bool value) {
    _isPaused = value;
    _notify();
  }

  void show(Map<String, dynamic> message, {int variant = 0}) {
    _message = message;
    _variant = variant;
    _notify();
  }

  void hide() {
    _message = null;
    _isOpen = false;
    _notify();
  }

  /// Screens call [show] and [hide] while widgets are built or removed, when
  /// listeners may not rebuild yet.
  void _notify() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduler.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Puts the phone next to [child] while [controller] has a message.
///
/// Must sit in `MaterialApp.builder`, above the dashboard's own Navigator: the
/// package's renderers open dialogs on the root Navigator, which has to be the
/// phone's and not the dashboard's.
class PreviewHost extends StatefulWidget {
  const PreviewHost({required this.controller, required this.child, super.key});

  final PreviewController controller;
  final Widget child;

  @override
  State<PreviewHost> createState() => _PreviewHostState();
}

class _PreviewHostState extends State<PreviewHost> {
  static const _wideFrom = 1000.0;
  static const _panelWidth = 380.0;

  final _page = FocusScopeNode(debugLabel: 'Page');
  final _panel = FocusScopeNode(
    debugLabel: 'Preview',
    traversalEdgeBehavior: TraversalEdgeBehavior.leaveFlutterView,
  );

  @override
  void dispose() {
    _page.dispose();
    _panel.dispose();
    super.dispose();
  }

  void _close() {
    widget.controller.isOpen = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _page.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    assert(
      Navigator.maybeOf(context) == null,
      'Put PreviewHost in MaterialApp.builder, above the Navigator.',
    );
    return Actions(
      actions: {
        NextFocusIntent: _NextFocus(_page, _panel),
        PreviousFocusIntent: _PreviousFocus(_page, _panel),
      },
      child: ListenableBuilder(
        listenable: widget.controller,
        child: FocusScope(node: _page, child: widget.child),
        builder: (context, page) => LayoutBuilder(
          builder: (context, constraints) => _layout(
            context,
            Size(constraints.maxWidth, constraints.maxHeight),
            page!,
          ),
        ),
      ),
    );
  }

  Widget _layout(BuildContext context, Size size, Widget page) {
    final controller = widget.controller;
    final message = controller.isPaused ? null : controller.message;
    final wide = size.width >= _wideFrom;
    final beside = message != null && wide;
    final covered = message != null && !wide && widget.controller.isOpen;

    Widget panel({VoidCallback? onBack}) => FocusScope(
      node: _panel,
      child: PhonePanel(
        message: message!,
        variant: widget.controller.variant,
        onBack: onBack,
      ),
    );

    // The page always has the same place in the tree, so it keeps its state.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: covered,
          child: ExcludeSemantics(
            excluding: covered,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                            size: Size(
                              size.width - (beside ? _panelWidth : 0),
                              size.height,
                            ),
                          ),
                          child: page,
                        ),
                      ),
                      if (message != null && !wide)
                        Material(
                          elevation: 3,
                          child: SizedBox(
                            width: double.infinity,
                            child: TextButton.icon(
                              onPressed: () => widget.controller.isOpen = true,
                              icon: const Icon(Icons.smartphone),
                              label: const Text('Show preview'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (beside) SizedBox(width: _panelWidth, child: panel()),
              ],
            ),
          ),
        ),
        if (covered)
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _close,
            },
            child: panel(onBack: _close),
          ),
      ],
    );
  }
}

/// In a browser, Tab on the last field of a page leaves Flutter. The phone's
/// controls are not part of the page, so Tab goes there first.
class _NextFocus extends NextFocusAction {
  _NextFocus(this.page, this.panel);

  final FocusScopeNode page;
  final FocusScopeNode panel;

  @override
  bool invoke(NextFocusIntent intent) {
    final fromPage = page.hasFocus;
    if (super.invoke(intent)) return true;
    if (!fromPage || panel.context == null) return false;
    panel.requestFocus();
    return panel.focusedChild != null || panel.nextFocus();
  }
}

class _PreviousFocus extends PreviousFocusAction {
  _PreviousFocus(this.page, this.panel);

  final FocusScopeNode page;
  final FocusScopeNode panel;

  @override
  bool invoke(PreviousFocusIntent intent) {
    final fromPanel = panel.hasFocus;
    if (super.invoke(intent)) return true;
    if (!fromPanel || !page.canRequestFocus) return false;
    var scope = page;
    while (scope.focusedChild is FocusScopeNode) {
      scope = scope.focusedChild! as FocusScopeNode;
    }
    if (scope.focusedChild == null) return scope.previousFocus();
    scope.requestFocus();
    return true;
  }
}
