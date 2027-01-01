import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'support/host.dart';

void main() {
  tearDown(() => IamService.instance?.dispose());

  Future<void> launch(WidgetTester tester) async {
    unawaited(IamService.instance!.onAppLaunch());
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester, Host host) async {
    await pumpApp(tester, host);
    IamService.init(host, store: InMemoryIamStateStore());
    await launch(tester);
  }

  const buttons = {
    'primaryCta': {'label': 'Go', 'action': 'deep_link', 'url': '/details'},
    'secondaryCta': {'label': 'Later', 'action': 'close'},
  };

  for (final behavior in ['do_not_show_again', 'allow_retry']) {
    for (final button in ['Go', 'Later']) {
      testWidgets('a tap on $button stops a message with $behavior', (
        tester,
      ) async {
        final host = Host([
          message(
            'm',
            frequency: {'dismissBehavior': behavior},
            content: buttons,
          ),
        ]);
        await start(tester, host);
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();

        await launch(tester);

        expect(find.byType(Dialog), findsNothing);
        expect(host.events, ['iam_message_shown', 'iam_cta_clicked']);
      });
    }
  }

  testWidgets('the next message gets its turn after a tap', (tester) async {
    await start(tester, Host([message('a', content: buttons), message('b')]));
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();

    await launch(tester);

    expect(find.text('b'), findsOneWidget);
  });

  testWidgets('the × still brings back a message with allow_retry', (
    tester,
  ) async {
    await start(tester, Host([message('m', content: buttons)]));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await launch(tester);

    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('resetState brings back a tapped message', (tester) async {
    await start(tester, Host([message('m', content: buttons)]));
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();

    await IamService.instance!.resetState();
    await launch(tester);

    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('a trigger sent while the tap is tracked does not show it '
      'again', (tester) async {
    // An app that passes every analytics event on as a trigger.
    final host = Host([
      message('m', trigger: onEvent('iam_cta_clicked'), content: buttons),
    ])..onTrack = (name) => unawaited(IamService.instance!.onEvent(name));
    await pumpApp(tester, host);
    final service = IamService.init(host, store: _SlowStore());
    unawaited(service.onEvent('iam_cta_clicked'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
  });
}

/// Takes its time to save, like a real disk.
class _SlowStore extends InMemoryIamStateStore {
  @override
  Future<IamMessageState> mutate(
    String messageId,
    IamMessageState Function(IamMessageState current) update,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.mutate(messageId, update);
  }
}
