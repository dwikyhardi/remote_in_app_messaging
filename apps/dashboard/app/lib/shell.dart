import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'address.dart';
import 'api.dart';
import 'dashboard.dart';
import 'messages.dart';
import 'pages/account.dart';
import 'pages/check.dart';
import 'pages/delivery.dart';
import 'pages/edit_message.dart';
import 'pages/history.dart';
import 'pages/messages.dart';
import 'pages/publish.dart';
import 'pages/settings.dart';
import 'widgets.dart';

/// What every page of an environment works with.
class EnvData {
  const EnvData({
    required this.dashboard,
    required this.address,
    required this.api,
    required this.app,
    required this.env,
    required this.draft,
    required this.refresh,
    required this.use,
  });

  final Dashboard dashboard;
  final Address address;
  final EnvApi api;
  final AppInfo app;
  final EnvInfo env;
  final Draft draft;

  /// Loads the app list and the draft again. The old ones stay on screen.
  final Future<void> Function() refresh;

  /// Shows a draft the server just answered with.
  final ValueChanged<Draft> use;

  Uri get readAddress => dashboard.api.base.resolve(env.readPath);

  void go(String page, [String? item]) => dashboard.go(address.to(page, item));
}

const Map<String, (String, IconData)> _pages = {
  'messages': ('Messages', Icons.chat_bubble_outline),
  'check': ('Who sees it', Icons.person_search_outlined),
  'publish': ('Publish', Icons.publish_outlined),
  'history': ('History', Icons.history),
  'delivery': ('Delivery', Icons.cloud_outlined),
  'settings': ('Settings', Icons.settings_outlined),
};

/// The frame around every page of one environment.
class EnvShell extends StatefulWidget {
  const EnvShell({required this.dashboard, required this.address, super.key});

  final Dashboard dashboard;
  final Address address;

  @override
  State<EnvShell> createState() => _EnvShellState();
}

class _EnvShellState extends State<EnvShell> {
  late final EnvApi _api = widget.dashboard.api.env(_address.app, _address.env);
  Draft? _draft;
  Object? _error;

  Address get _address => widget.address;

  AppInfo? get _app => widget.dashboard.apps
      .where((app) => app.slug == _address.app)
      .firstOrNull;

  EnvInfo? get _env =>
      _app?.envs.where((env) => env.slug == _address.env).firstOrNull;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<AppInfo>? apps;
    Draft? draft;
    Object? failure;
    // Both at the same time. The error, if any, is thrown by the await below.
    final loadingDraft = _api.draft()..ignore();
    try {
      apps = await widget.dashboard.api.apps();
      draft = await loadingDraft;
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    if (failure != null && _draft != null) {
      // Keeps the page, and with it whatever the user typed.
      notify(ScaffoldMessenger.of(context), '$failure', isError: true);
      return;
    }
    setState(() {
      _error = failure;
      _draft = draft;
      if (apps != null) widget.dashboard.apps = apps;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 840;
      return Scaffold(
        appBar: AppBar(
          title: _Switcher(
            dashboard: widget.dashboard,
            address: _address,
            label: _env == null
                ? '${_address.app} / ${_address.env}'
                : '${_app!.name} / ${_env!.name}',
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Load again',
              onPressed: widget.dashboard.reload,
            ),
            AccountMenu(dashboard: widget.dashboard),
          ],
        ),
        drawer: wide ? null : _drawer(),
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide) ...[_rail(), const VerticalDivider(width: 1)],
            // The key keeps the page when the rail comes or goes.
            Expanded(key: const ValueKey('page'), child: _body()),
          ],
        ),
      );
    },
  );

  int get _changes => _draft == null ? 0 : unpublishedCount(_draft!);

  int get _selected => Address.pages.indexOf(
    _address.page == 'new' ? 'messages' : _address.page,
  );

  void _open(int index) =>
      widget.dashboard.go(_address.to(Address.pages[index]));

  Widget _icon(String page) {
    final icon = Icon(_pages[page]!.$2);
    return page == 'publish' && _changes > 0
        ? Badge(
            label: Text(
              '$_changes',
              semanticsLabel: '$_changes not published yet',
            ),
            child: icon,
          )
        : icon;
  }

  Widget _rail() => NavigationRail(
    extended: true,
    scrollable: true,
    minExtendedWidth: 180,
    selectedIndex: _selected,
    onDestinationSelected: _open,
    destinations: [
      for (final page in Address.pages)
        NavigationRailDestination(
          icon: _icon(page),
          label: Text(_pages[page]!.$1),
        ),
    ],
  );

  Widget _drawer() => Builder(
    builder: (context) => NavigationDrawer(
      selectedIndex: _selected,
      onDestinationSelected: (index) {
        Navigator.pop(context);
        _open(index);
      },
      children: [
        const SizedBox(height: 16),
        for (final page in Address.pages)
          NavigationDrawerDestination(
            icon: _icon(page),
            label: Flexible(child: Text(_pages[page]!.$1)),
          ),
      ],
    ),
  );

  Widget _body() {
    if (_error case final error?) {
      if (error is ApiException && error.code == 'not_found') {
        return EmptyPage(
          'There is no environment at this address. It may have been deleted.',
          action: 'Show all apps',
          onAction: () => widget.dashboard.go(Address.home),
        );
      }
      return ErrorBox(
        error: error,
        onRetry: () {
          setState(() => _error = null);
          unawaited(_load());
        },
      );
    }
    final draft = _draft;
    final env = _env;
    if (draft == null || env == null) return const LoadingBox();

    final data = EnvData(
      dashboard: widget.dashboard,
      address: _address,
      api: _api,
      app: _app!,
      env: env,
      draft: draft,
      refresh: _load,
      use: (draft) {
        if (mounted) setState(() => _draft = draft);
      },
    );
    return switch ((_address.page, _address.item)) {
      ('new', final layout) => NewMessagePage(data: data, layout: layout),
      ('messages', final id?) => EditMessagePage(data: data, id: id),
      ('check', _) => CheckPage(data: data),
      ('publish', _) => PublishPage(data: data),
      ('history', final number?) => VersionPage(
        data: data,
        number: int.parse(number),
      ),
      ('history', _) => HistoryPage(data: data),
      ('delivery', _) => DeliveryPage(data: data),
      ('settings', _) => SettingsPage(data: data),
      _ => MessagesPage(data: data),
    };
  }
}

/// Moves between apps and environments and stays on the same kind of page.
class _Switcher extends StatelessWidget {
  const _Switcher({
    required this.dashboard,
    required this.address,
    required this.label,
  });

  final Dashboard dashboard;
  final Address address;
  final String label;

  @override
  Widget build(BuildContext context) {
    final page = address.page == 'new' ? 'messages' : address.page;
    return MenuAnchor(
      menuChildren: [
        for (final app in dashboard.apps)
          for (final env in app.envs)
            MenuItemButton(
              leadingIcon: Icon(
                app.slug == address.app && env.slug == address.env
                    ? Icons.check
                    : null,
              ),
              onPressed: () => dashboard.go(Address(app.slug, env.slug, page)),
              child: Text('${app.name} / ${env.name}'),
            ),
        const Divider(),
        MenuItemButton(
          onPressed: () => dashboard.go(Address.home),
          child: const Text('All apps and environments'),
        ),
      ],
      builder: (context, menu, _) => Tooltip(
        message: 'Change app or environment',
        child: TextButton(
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              const Icon(Icons.arrow_drop_down),
            ],
          ),
        ),
      ),
    );
  }
}
