import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/api.dart';
import 'package:iam_dashboard_app/main.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';

/// A message apps accept, with any [extra] fields on top.
Json message(String id, {String? title, Json extra = const {}}) => {
  'id': id,
  'enabled': true,
  'layout': 'modal',
  'trigger': {'type': 'on_launch'},
  'variants': [
    {
      'weight': 100,
      'content': {
        'title': title ?? 'Title of $id',
        'body': 'Text of $id',
        'primaryCta': {'label': 'OK', 'action': 'close'},
      },
    },
  ],
  ...extra,
};

const shop = '/shop/production';

extension AppTester on WidgetTester {
  /// Starts the dashboard at [address], the part after `#`.
  Future<void> open(
    FakeServer server,
    String address, {
    Size size = const Size(1280, 1600),
    double textScale = 1,
  }) async {
    view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    platformDispatcher
      ..defaultRouteNameTestValue = address
      ..textScaleFactorTestValue = textScale;
    addTearDown(() {
      view.reset();
      platformDispatcher.clearAllTestValues();
    });
    await pumpWidget(
      DashboardApp(
        key: UniqueKey(),
        client: server.client,
        base: Uri.parse('https://iam.example.com/'),
      ),
    );
    await pumpAndSettle();
  }

  /// What the browser does for its back button or a typed address.
  Future<void> browseTo(String address) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': address}),
      ),
      (_) {},
    );
    await pumpAndSettle();
  }

  Future<void> tapText(String text) async {
    await ensureVisible(find.text(text).last);
    await tap(find.text(text).last);
    await pumpAndSettle();
  }

  /// Two taps before the screen can change.
  Future<void> doubleTapText(String text) async {
    final target = find.text(text).last;
    await ensureVisible(target);
    await tap(target);
    // A dialog that opened may have taken this one.
    await tap(target, warnIfMissed: false);
    await pumpAndSettle();
  }

  Future<void> type(String label, String text) async {
    final field = find.widgetWithText(TextField, label).last;
    await ensureVisible(field);
    await enterText(field, text);
    await pumpAndSettle();
  }

  /// Opens the menu of a message and picks [action].
  Future<void> pick(String id, String action) async {
    await tap(find.byTooltip('More for $id'));
    await pumpAndSettle();
    await tapText(action);
  }
}

/// The address the app last put into the address bar.
List<String> watchAddressBar(WidgetTester tester) {
  final seen = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.navigation,
    (call) async {
      if (call.method == 'routeInformationUpdated') {
        seen.add((call.arguments as Map)['uri'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      null,
    ),
  );
  return seen;
}
