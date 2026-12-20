import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Which page is open: the part of the browser address after `#`.
@immutable
class Address {
  const Address(this.app, this.env, this.page, [this.item]);

  /// Reads an address people may have typed or cut off; anything unknown opens
  /// the closest page that exists.
  factory Address.parse(Uri uri) {
    final List<String> parts;
    try {
      parts = [...uri.pathSegments.where((part) => part.isNotEmpty)];
    } on Object {
      return home; // Broken percent signs.
    }
    if (parts.length < 2) return home;
    final app = parts[0];
    final env = parts[1];
    return switch (parts.sublist(2)) {
      ['messages', 'new'] when !uri.queryParameters.containsKey('id') =>
        Address(app, env, 'new', uri.queryParameters['layout']),
      ['messages'] when _isLostInPath(uri.queryParameters['id']) => Address(
        app,
        env,
        'messages',
        uri.queryParameters['id'],
      ),
      ['messages', final id] => Address(app, env, 'messages', id),
      ['history', final number] when int.tryParse(number) != null => Address(
        app,
        env,
        'history',
        number,
      ),
      [final page, ...] when pages.contains(page) => Address(app, env, page),
      _ => Address(app, env, 'messages'),
    };
  }

  /// The list of apps and environments.
  static const home = Address('', '', '');

  static const pages = [
    'messages',
    'check',
    'publish',
    'history',
    'delivery',
    'settings',
  ];

  final String app;
  final String env;

  /// One of [pages], `new` for a message that is not saved yet, or empty.
  final String page;

  /// A message id, a version number, or the layout of a new message.
  final String? item;

  bool get isHome => page.isEmpty;

  /// Browsers drop `.` and `..` from a path.
  static bool _isLostInPath(String? item) => item == '.' || item == '..';

  Address to(String page, [String? item]) => Address(app, env, page, item);

  Uri get uri {
    if (isHome) return Uri(path: '/');
    final item = this.item;
    return Uri(
      pathSegments: [
        '',
        app,
        env,
        if (page == 'new') ...['messages', 'new'] else page,
        if (page != 'new' && !_isLostInPath(item)) ?item,
      ],
      queryParameters: switch ((page, item)) {
        ('new', final layout?) => {'layout': layout},
        // `messages/new` is the page for a new message.
        ('messages', 'new') => {'id': ''},
        ('messages', final id?) when _isLostInPath(id) => {'id': id},
        _ => null,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Address &&
      other.app == app &&
      other.env == env &&
      other.page == page &&
      other.item == item;

  @override
  int get hashCode => Object.hash(app, env, page, item);
}

class AddressParser extends RouteInformationParser<Address> {
  const AddressParser();

  @override
  Future<Address> parseRouteInformation(
    RouteInformation routeInformation,
  ) => SynchronousFuture(Address.parse(routeInformation.uri));

  @override
  RouteInformation restoreRouteInformation(Address configuration) =>
      RouteInformation(uri: configuration.uri);
}
