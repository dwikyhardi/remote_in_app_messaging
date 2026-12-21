import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';
import 'package:remote_in_app_messaging/src/domain/iam_address.dart';

/// The same addresses the dashboard's own checks refuse.
const _unsafe = <String>[
  'javascript:alert(1)',
  'JavaScript:alert(1)',
  ' java\tscript:alert(1)',
  '\njavascript:alert(1)',
  '\u0000javascript:alert(1)',
  'java\r\nscript:alert(1)',
  'data:text/html,<b>hi</b>',
  'data:image/png;base64,AAAA',
  'VBScript:msgbox(1)',
  'file:///etc/passwd',
  'FILE:/a.svg',
];
const _safe = <String>[
  '/sale',
  'myapp://sale',
  'javascript-tips',
  '/help?topic=javascript:alert(1)',
  'https://example.com/data:x',
  'assets/sale.png',
];

class _Opener implements IamHostBindings {
  final opened = <String>[];

  @override
  Future<bool> openDeepLink(String url) async {
    opened.add(url);
    return true;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    opened.add(url);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('isUnsafeAddress knows the four kinds, however they are written', () {
    for (final address in _unsafe) {
      expect(isUnsafeAddress(address), isTrue, reason: address);
    }
    for (final address in _safe) {
      expect(isUnsafeAddress(address), isFalse, reason: address);
    }
  });

  test('a button never hands such an address to the app', () async {
    final bindings = _Opener();
    final dispatcher = IamCtaDispatcher(bindings: bindings);
    Future<IamCtaResult> tap(IamActionType action, String url) =>
        dispatcher.dispatch(
          IamCtaActionParams(
            cta: IamCta(label: 'Open', action: action, url: url),
          ),
        );
    for (final action in [IamActionType.deepLink, IamActionType.externalUrl]) {
      for (final address in _unsafe) {
        expect(await tap(action, address), IamCtaResult.invalidPath);
      }
    }
    expect(bindings.opened, isEmpty);
    expect(
      await tap(IamActionType.deepLink, 'myapp://sale'),
      IamCtaResult.success,
    );
    expect(bindings.opened, ['myapp://sale']);
  });

  testWidgets('an image with such an address is left out, even for the app\'s '
      'own image builder', (tester) async {
    final asked = <String>[];
    Future<void> show(String imageUrl) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IamBody(
            content: IamContent(title: 'Title', imageUrl: imageUrl),
            onPrimaryCta: () {},
            onSecondaryCta: () {},
            onClose: () {},
            imageBuilder: (context, url) {
              asked.add(url);
              return const SizedBox(width: 10, height: 10);
            },
          ),
        ),
      ),
    );
    for (final address in _unsafe) {
      await show(address);
      expect(find.text('Title'), findsOneWidget);
    }
    expect(asked, isEmpty);
    await show('https://example.com/a.png');
    expect(asked, ['https://example.com/a.png']);
  });

  testWidgets('an image-only message with such an address shows nothing', (
    tester,
  ) async {
    late Future<IamRenderResult> result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = const ImageOnlyModalIamRenderer().show(
              context: context,
              content: const IamContent(imageUrl: 'data:image/png;base64,AAAA'),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
    expect((await result).outcome, IamRenderOutcome.dismissed);
  });
}
