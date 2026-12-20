import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'address.dart';
import 'api.dart';
import 'messages.dart';
import 'pages/account.dart';
import 'pages/apps.dart';
import 'preview/phone_preview.dart';
import 'shell.dart';
import 'widgets.dart';

/// Who is logged in and which page is open.
class Dashboard extends RouterDelegate<Address> with ChangeNotifier {
  Dashboard(this.api, this.preview) {
    api.onLoginRequired = _loginGone;
    unawaited(_start());
  }

  final Api api;
  final PreviewController preview;
  final _navigator = GlobalKey<NavigatorState>();

  Session? _session;
  Object? _startError;

  Address _address = Address.home;

  /// Counts page openings, so that opening a page always loads it again.
  int _visit = 0;
  ModalRoute<void>? _pageRoute;
  bool _asking = false;

  /// Whether the page under the login screen must survive, because the login
  /// ended while it was open.
  bool _keepPage = false;

  /// Last known apps, so that the switcher does not flicker between pages.
  List<AppInfo> apps = [];

  /// What the message list was searching for, per environment.
  final filters = <String, MessageFilter>{};

  Session? get session => _session;

  Address get address => _address;

  /// What leaving would lose, by page. Every other page is an editor.
  static const _unsaved = {
    'settings': 'The text you pasted is not imported yet. Leaving drops it.',
    'delivery':
        'You did not copy the token. It is shown only this once, so leaving '
        'loses it.',
  };

  /// Editors announce unsaved changes with a [PopScope] that refuses to pop.
  bool get _hasUnsavedChanges {
    final route = _pageRoute;
    return route != null &&
        route.isActive &&
        route.popDisposition == RoutePopDisposition.doNotPop;
  }

  @override
  Address get currentConfiguration => _address;

  /// The browser's back and forward buttons, and typed addresses.
  ///
  /// When the user decides to stay, the address has not changed here, and the
  /// router puts it back into the address bar.
  @override
  Future<void> setNewRoutePath(Address configuration) {
    if (configuration != _address) go(configuration);
    return SynchronousFuture(null);
  }

  // On the web there is no back button outside the browser's own.
  @override
  Future<bool> popRoute() => _navigator.currentState!.maybePop();

  /// Opens [target], asking first when that would lose unsaved changes.
  void go(Address target) => _ifFineToLeave(() => open(target));

  /// Opens [target] without asking.
  void open(Address target) {
    _address = target;
    _visit++;
    if (_session?.username == null) _keepPage = false;
    notifyListeners();
  }

  /// Loads the open page again.
  void reload() => go(_address);

  Future<void> _ifFineToLeave(VoidCallback leave) async {
    if (!_hasUnsavedChanges) return leave();
    if (_asking) return;
    _asking = true;
    preview.isOpen = false; // On a narrow screen the phone would cover this.
    final agreed = await confirm(
      _navigator.currentContext!,
      title: 'Leave without saving?',
      text:
          _unsaved[_address.page] ??
          'You changed this message and did not save it. '
              'Leaving drops those changes.',
      action: 'Leave without saving',
      cancel: 'Stay',
    );
    _asking = false;
    if (agreed) leave();
  }

  Future<void> _start() async {
    _startError = null;
    try {
      _session = await api.session();
    } on Object catch (error) {
      _startError = error;
    }
    notifyListeners();
  }

  void loggedIn(Session session) {
    _session = session;
    // A page with unsaved changes stays as it is; any other loads again.
    if (!_hasUnsavedChanges) _visit++;
    _keepPage = false;
    preview.isPaused = false;
    notifyListeners();
  }

  void _loginGone() {
    if (_session?.username == null) return;
    _keepPage = true;
    preview
      ..isOpen = false
      ..isPaused = true;
    _session = Session.loggedOut(_session!);
    notifyListeners();
  }

  void logOut() => _ifFineToLeave(() async {
    if (!await attempt(_navigator.currentContext!, api.logout)) return;
    _session = Session.loggedOut(_session!);
    apps = [];
    filters.clear();
    notifyListeners();
  });

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Navigator(
      key: _navigator,
      onDidRemovePage: (_) {},
      pages: [
        if (session == null)
          _ScreenPage(
            key: ValueKey('start $_startError'),
            child: StartPage(error: _startError, onRetry: _retryStart),
          )
        else if (session.setupRequired)
          _ScreenPage(
            key: const ValueKey('setup'),
            child: SetupPage(dashboard: this),
          )
        else ...[
          if (session.username != null || _keepPage)
            _ScreenPage(
              key: ValueKey(('page', _visit)),
              onCreated: (route) => _pageRoute = route,
              child: _address.isHome
                  ? AppsPage(dashboard: this)
                  : EnvShell(dashboard: this, address: _address),
            ),
          if (session.username == null)
            _ScreenPage(
              key: const ValueKey('login'),
              child: LoginPage(dashboard: this, again: _keepPage),
            ),
        ],
      ],
    );
  }

  void _retryStart() {
    _startError = null;
    notifyListeners();
    unawaited(_start());
  }
}

/// A page that appears at once. What it shows never changes for one [key].
class _ScreenPage extends Page<void> {
  const _ScreenPage({required super.key, required this.child, this.onCreated});

  final Widget child;
  final ValueChanged<ModalRoute<void>>? onCreated;

  @override
  Route<void> createRoute(BuildContext context) {
    final route = PageRouteBuilder<void>(
      settings: this,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => child,
    );
    onCreated?.call(route);
    return route;
  }
}
