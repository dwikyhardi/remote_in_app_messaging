import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

// The warnings say what the package really draws. These tests draw it, so a
// package change that makes a warning wrong is noticed.

const Map<String, IamRenderer> renderers = {
  'modal': ModalIamRenderer(),
  'bottom_sheet': BottomSheetIamRenderer(),
  'fullscreen': FullscreenIamRenderer(),
  'image_only_modal': ImageOnlyModalIamRenderer(),
};

/// Shows [content] the way the package does. The list holds the result once
/// the message is closed.
Future<List<IamRenderResult>> show(
  WidgetTester tester,
  Map<String, dynamic> content, {
  String layout = 'modal',
  bool closeButton = true,
  String? warning,
}) async {
  final raw = {
    'id': 'x',
    'layout': layout,
    'showCloseButton': closeButton,
    'frequency': {'maxImpressions': 1},
    'variants': [
      {'content': content},
    ],
  };
  final codes = [for (final issue in checkMessage(raw)) issue.code];
  expect(codes, warning == null ? isEmpty : contains(warning));

  final message = const InAppMessagesParser().parseMap([raw]).single;
  final results = <IamRenderResult>[];
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: const Scaffold(body: Text('App')),
    ),
  );
  unawaited(
    renderers[layout]!
        .show(
          context: tester.element(find.text('App')),
          content: message.variants.single.content,
          showCloseButton: message.showCloseButton,
        )
        .then(results.add),
  );
  await tester.pump();
  // Not pumpAndSettle: an image that is still loading spins forever.
  await tester.pump(const Duration(seconds: 1));
  return results;
}

Map<String, dynamic> button([Map<String, dynamic> more = const {}]) => {
  'label': 'Tap me',
  ...more,
};

/// The close button of the package.
Finder get close => find.bySemanticsIdentifier('iam-close-button');

void main() {
  testWidgets('any button closes a full screen, even without an address', (
    tester,
  ) async {
    final results = await show(
      tester,
      {
        'title': 'Hello',
        'primaryCta': button({'action': 'deep_link'}),
      },
      layout: 'fullscreen',
      closeButton: false,
      warning: 'no_clear_way_to_close',
    );
    expect(close, findsNothing);
    await tester.tap(find.text('Tap me'));
    await tester.pumpAndSettle();
    expect(results.single.outcome, IamRenderOutcome.ctaTapped);
  });

  testWidgets('a disabled button keeps people on a full screen', (
    tester,
  ) async {
    final results = await show(
      tester,
      {
        'title': 'Hello',
        'primaryCta': button(),
        'style': {
          'primaryCtaStyle': {'enabled': false},
        },
      },
      layout: 'fullscreen',
      closeButton: false,
      warning: 'no_way_to_close',
    );
    await tester.tap(find.text('Tap me'));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(find.text('Hello'), findsOneWidget);
  });

  for (final layout in ['modal', 'bottom_sheet']) {
    testWidgets('a tap next to a $layout closes it', (tester) async {
      final results = await show(
        tester,
        {'title': 'Hello'},
        layout: layout,
        closeButton: false,
      );
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(results.single.outcome, IamRenderOutcome.dismissed);
    });
  }

  testWidgets('image-only without image shows nothing', (tester) async {
    final results = await show(
      tester,
      {'title': 'Hello'},
      layout: 'image_only_modal',
      warning: 'image_missing',
    );
    expect(results.single.outcome, IamRenderOutcome.dismissed);
    expect(find.text('Hello'), findsNothing);
  });

  testWidgets('image-only ignores texts and a disabled button', (
    tester,
  ) async {
    const imageUrl = 'https://example.com/a.png';
    // Loads at once. Without its image the message closes.
    final image = (await tester.runAsync(
      () => createTestImage(width: 100, height: 100, cache: false),
    ))!;
    imageCache.putIfAbsent(
      const NetworkImage(imageUrl),
      () => OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: image)),
      ),
    );
    addTearDown(imageCache.clear);
    final results = await show(
      tester,
      {
        'body': 'Hidden',
        'imageUrl': imageUrl,
        'primaryCta': button({
          'style': {'enabled': false},
        }),
      },
      layout: 'image_only_modal',
      warning: 'no_effect',
    );
    expect(find.text('Hidden'), findsNothing);
    await tester.tap(find.byType(IamImage));
    await tester.pump(const Duration(seconds: 1));
    expect(results.single.outcome, IamRenderOutcome.ctaTapped);
  });

  for (final (named, right, bottom, warning) in [
    ('top_left', false, false, null),
    ('top_center', true, false, 'close_button_corner'),
    ('top_right', true, false, null),
    ('center_left', false, false, 'close_button_corner'),
    ('center', true, false, 'close_button_corner'),
    ('center_right', true, false, 'close_button_corner'),
    ('bottom_left', false, true, null),
    ('bottom_center', true, true, 'close_button_corner'),
    ('bottom_right', true, true, null),
  ]) {
    testWidgets('close button at $named', (tester) async {
      await show(tester, {
        'title': 'Hello',
        'body': 'One\nTwo\nThree\nFour\nFive',
        'style': {
          'closeButtonAlignment': {'named': named},
        },
      }, warning: warning);
      final box = tester.getRect(find.byType(IamBody));
      final at = tester.getCenter(close);
      expect(at.dx > box.center.dx, right);
      expect(at.dy > box.center.dy, bottom);
    });
  }

  testWidgets('style.showCloseButton can only hide the button', (tester) async {
    for (final layout in ['modal', 'bottom_sheet', 'fullscreen']) {
      final content = {'title': 'Hello', 'primaryCta': button()};
      await show(tester, content, layout: layout);
      expect(close, findsOneWidget, reason: layout);
      await show(tester, {
        ...content,
        'style': {'showCloseButton': false},
      }, layout: layout);
      expect(close, findsNothing, reason: layout);
      await show(
        tester,
        {
          ...content,
          'style': {'showCloseButton': true},
        },
        layout: layout,
        closeButton: false,
        warning: 'no_effect',
      );
      expect(close, findsNothing, reason: layout);
    }
  });

  testWidgets('a button has its own size without a size for all', (
    tester,
  ) async {
    await show(tester, {
      'title': 'Hello',
      'primaryCta': button({
        'style': {
          'minimumSize': {'height': 90},
        },
      }),
    });
    expect(tester.getSize(find.byType(ElevatedButton)).height, 90);
  });

  testWidgets('button sizes and corners follow the content style', (
    tester,
  ) async {
    await show(tester, {
      'title': 'Hello',
      'primaryCta': button({
        'style': {
          'minimumSize': {'height': 90},
          'borderRadius': {'all': 3},
        },
      }),
      'style': {
        'ctaBorderRadius': {'all': 9},
        'ctaMinimumSize': {'height': 50},
      },
    }, warning: 'no_effect');
    final style = tester
        .widget<ElevatedButton>(find.byType(ElevatedButton))
        .style!;
    expect(style.minimumSize!.resolve({}), const Size.fromHeight(50));
    expect(
      (style.shape!.resolve({})! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(9),
    );
  });

  testWidgets('own button style replaces the shared one whole', (tester) async {
    await show(tester, {
      'title': 'Hello',
      'primaryCta': button({
        'style': {'elevation': 3},
      }),
      'style': {
        'primaryCtaStyle': {'backgroundColor': '#FF0000'},
      },
    }, warning: 'no_effect');
    final style = tester
        .widget<ElevatedButton>(find.byType(ElevatedButton))
        .style!;
    expect(style.elevation!.resolve({}), 3);
    expect(style.backgroundColor?.resolve({}), isNull);
  });

  testWidgets('the second button has no background', (tester) async {
    await show(tester, {
      'title': 'Hello',
      'backgroundColor': '#FF0000',
      'primaryCta': {'label': 'First'},
      'secondaryCta': button({
        'style': {'backgroundColor': '#00FF00', 'elevation': 8},
      }),
    }, warning: 'no_effect');
    final style = tester.widget<TextButton>(find.byType(TextButton)).style!;
    expect(style.backgroundColor?.resolve({}), isNull);
    expect(style.elevation?.resolve({}), isNull);
  });

  testWidgets('baseline looks like start', (tester) async {
    Future<Rect> drawn(String align, [String? warning]) async {
      await show(
        tester,
        {
          'title': 'Hello',
          'body': 'A longer text',
          'style': {'crossAxisAlignment': align},
        },
        layout: 'bottom_sheet',
        warning: warning,
      );
      return tester.getRect(find.text('Hello'));
    }

    expect(await drawn('baseline', 'baseline_breaks'), await drawn('start'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a modal always centers', (tester) async {
    await show(tester, {
      'title': 'Hello',
      'style': {'crossAxisAlignment': 'start'},
    }, warning: 'no_effect');
    final column = find.descendant(
      of: find.byType(IamBody),
      matching: find.byType(Column),
    );
    expect(
      tester.widget<Column>(column).crossAxisAlignment,
      CrossAxisAlignment.center,
    );
  });

  for (final (name, style, warning) in [
    (
      'a negative padding',
      {
        'padding': {'all': -8},
      },
      'number_negative',
    ),
    ('a negative space', {'titleBottomSpacing': -8}, 'number_negative'),
  ]) {
    testWidgets('$name fails to draw', (tester) async {
      await show(
        tester,
        {'title': 'Hello', 'style': style},
        layout: 'bottom_sheet',
        warning: warning,
      );
      expect(tester.takeException(), isNotNull);
    });
  }

  testWidgets('a style for the title drops the size of the theme', (
    tester,
  ) async {
    double size() => tester.getSize(find.text('Hello')).height;
    await show(tester, {'title': 'Hello'});
    final normal = size();
    await show(tester, {
      'title': 'Hello',
      'style': {
        'titleStyle': {'color': '#112233'},
      },
    });
    expect(size(), lessThan(normal));
  });
}
