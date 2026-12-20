import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'helpers.dart';

void main() {
  FakeServer fullServer() {
    final server = FakeServer.withShop();
    server.production
      ..keys = {'main': 'demo-project'}
      ..remoteSettings = {'key': 'main', 'parameter': 'in_app_messages'}
      ..tokens.add({
        'id': 1,
        'name': 'Android',
        'createdAt': '2026-12-01T08:00:00Z',
      })
      ..add(message('promo'))
      ..publish()
      ..add(message('broken', extra: {'layout': 'hologram'}));
    return server;
  }

  for (final brightness in Brightness.values) {
    testWidgets('buttons have names and text has contrast, $brightness', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      for (final page in [
        '/',
        '$shop/messages',
        '$shop/messages/new',
        '$shop/publish',
        '$shop/history/1',
        '$shop/delivery',
        '$shop/settings',
      ]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.open(fullServer(), page);
        await expectLater(
          tester,
          meetsGuideline(labeledTapTargetGuideline),
          reason: page,
        );
        await expectLater(
          tester,
          meetsGuideline(textContrastGuideline),
          reason: page,
        );
        expect(
          Theme.of(tester.element(find.byType(Scaffold).first)).colorScheme,
          dashboardTheme(brightness).colorScheme,
        );
      }
      semantics.dispose();
    });
  }

  testWidgets('the keyboard alone can open and move a message', (tester) async {
    final server = fullServer();
    await tester.open(server, '$shop/messages');
    var steps = 0;
    Future<void> tabTo(String tooltip) async {
      final target = tester.element(find.byTooltip(tooltip));
      bool reached() {
        var found = false;
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
          found = e == target;
          return !found;
        });
        return found;
      }

      while (!reached() && steps++ < 60) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
    }

    await tabTo('Move broken up');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      [
        for (final m in server.production.messages) m.id,
      ],
      ['broken', 'promo'],
    );
  });
}
