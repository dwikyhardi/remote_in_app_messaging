import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

/// A host app with a real navigator. Tests replace the parts they are about.
class Host extends IamHostBindings {
  Host(this.messages);

  List<Map<String, Object?>> messages;
  Future<String> Function()? onLoad;
  Future<bool> Function(String url)? onDeepLink;
  void Function(String name)? onTrack;
  bool enabled = true;
  String userId = 'u1';
  final events = <String>[];
  final errors = <Object>[];
  final links = <String>[];

  String get payload => jsonEncode({'messages': messages});

  @override
  final navigatorKey = GlobalKey<NavigatorState>();

  NavigatorState get navigator => navigatorKey.currentState!;

  @override
  Future<String> loadMessagesJson() async => await onLoad?.call() ?? payload;

  @override
  bool isEnabled() => enabled;

  @override
  IamUserContext currentUser() => IamUserContext(
    userId: userId,
    platform: 'android',
    env: 'production',
    appVersion: '1.0.0',
  );

  @override
  void trackEvent(String name, Map<String, dynamic> params) {
    events.add(name);
    onTrack?.call(name);
  }

  @override
  Future<bool> openDeepLink(String url) async {
    links.add(url);
    return await onDeepLink?.call(url) ?? true;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    links.add(url);
    return true;
  }

  @override
  void logInfo(String message, {Map<String, Object?>? data}) {}

  @override
  void logError(Object error, [StackTrace? stackTrace, String? context]) =>
      errors.add(error);
}

/// A message titled [id]. By default it shows at launch and after each dismiss.
Map<String, Object?> message(
  String id, {
  Object trigger = const {'type': 'on_launch'},
  String layout = 'modal',
  Object frequency = const {'dismissBehavior': 'allow_retry'},
  Object? link,
  Map<String, Object?> content = const {},
}) => {
  'id': id,
  'layout': layout,
  'trigger': trigger,
  'frequency': frequency,
  'variants': [
    {
      'content': {
        'title': id,
        if (link != null)
          'primaryCta': {'label': 'Go', 'action': 'deep_link', 'url': link},
        ...content,
      },
    },
  ],
};

Map<String, Object?> onEvent(String name) => {
  'type': 'on_event',
  'eventName': name,
};

Map<String, Object?> onRoute(String path) => {
  'type': 'on_route',
  'routePath': path,
};

/// Shows an app with the pages `/`, `/details` and `/login`.
Future<void> pumpApp(
  WidgetTester tester,
  Host host, {
  List<NavigatorObserver> observers = const [],
}) => tester.pumpWidget(
  MaterialApp(
    navigatorKey: host.navigatorKey,
    navigatorObservers: observers,
    routes: {
      for (final name in ['/', '/details', '/login'])
        name: (_) => Scaffold(body: Text('page $name')),
    },
  ),
);
