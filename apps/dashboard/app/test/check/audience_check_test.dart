import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/check/audience_check.dart';
import 'package:iam_dashboard_app/theme.dart';
import 'package:material_ui/material_ui.dart';

final messages = <Map<String, dynamic>>[
  {
    'id': 'ios_only',
    'targeting': {
      'platforms': ['ios'],
      'roles': ['admin', 'editor'],
    },
    'variants': [
      {
        'content': {'title': 'For iPhones'},
      },
    ],
  },
  {
    'id': 'welcome',
    'frequency': {'maxImpressions': 2},
    'variants': [
      {
        'content': {'title': 'Hello A'},
      },
      {
        'content': {'title': 'Hello B'},
      },
    ],
  },
  {
    'id': 'welcome_again',
    'variants': [
      {
        'content': {'title': 'Hello again'},
      },
    ],
  },
  {
    'id': 'sale_screen',
    'trigger': {'type': 'on_route', 'routePath': '/sale'},
    'startAt': '2026-05-01T00:00:00Z',
    'variants': [
      {
        'content': {'title': 'Sale'},
      },
    ],
  },
  {
    'id': 'gold_order',
    'trigger': {
      'type': 'on_event',
      'eventName': 'order_done',
      'eventParamsMatch': {'items': 3},
    },
    'variants': [
      {
        'content': {'title': 'Thank you'},
      },
    ],
  },
  {'id': 'broken', 'layout': 'popup'},
];

Future<void> show(
  WidgetTester tester, {
  Size size = const Size(1280, 900),
  List<Map<String, dynamic>>? list,
  double textScale = 1,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dashboardTheme(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: AudienceCheck(
            messages: list ?? messages,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder field(String label) => find.widgetWithText(TextField, label);

Future<void> type(WidgetTester tester, String label, String text) async {
  await tester.ensureVisible(field(label));
  await tester.enterText(field(label), text);
  // Enter closes the list of suggestions.
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('says what shows, what comes later, and why not', (tester) async {
    await show(tester);
    expect(find.text('This person sees "welcome".'), findsOneWidget);
    expect(find.textContaining('of 2: "Hello '), findsOneWidget);
    expect(
      find.text('Would fit too, but come later in the list'),
      findsOneWidget,
    );
    expect(find.text('Hello again'), findsOneWidget);
    expect(
      find.text('Only for ios; this person uses android.'),
      findsOneWidget,
    );
    expect(find.textContaining('Apps skip it because of "Layout"'), findsOne);
  });

  testWidgets('asks for what your own rules compare', (tester) async {
    await show(
      tester,
      list: [
        {
          'id': 'regulars',
          'targeting': {
            'rules': [
              {
                'attribute': 'plan',
                'values': ['gold', 'silver'],
              },
              {
                'attribute': 'points',
                'op': 'at_least',
                'values': ['100'],
              },
            ],
          },
          'variants': [
            {
              'content': {'title': 'Hello'},
            },
          ],
        },
      ],
    );
    expect(find.text('This person sees no message.'), findsOneWidget);
    await tap(tester, find.widgetWithText(ActionChip, 'silver'));
    expect(
      find.text('Only when "points" is at least 100; this person has none.'),
      findsOneWidget,
    );
    await type(tester, 'points', '120');
    expect(find.text('This person sees "regulars".'), findsOneWidget);
    await tap(tester, find.byTooltip('Remove silver'));
    expect(find.text('This person sees no message.'), findsOneWidget);
  });

  testWidgets('follows every change of the person', (tester) async {
    await show(tester);
    await type(tester, 'Phone system', 'ios');
    expect(find.text('This person sees "welcome".'), findsOneWidget);
    expect(
      find.text('Only for the role admin or editor; this person has no role.'),
      findsOneWidget,
    );
    await tap(tester, find.widgetWithText(ActionChip, 'editor'));
    expect(find.text('This person sees "ios_only".'), findsOneWidget);
    await tap(tester, find.byTooltip('Remove editor'));
    expect(find.text('This person sees "welcome".'), findsOneWidget);
    await type(tester, 'Roles', 'admin');
    expect(find.text('This person sees "ios_only".'), findsOneWidget);
  });

  testWidgets('a role may hold a comma', (tester) async {
    await show(
      tester,
      list: [
        {
          ...messages[2],
          'targeting': {
            'roles': ['Sales, EU'],
          },
        },
      ],
    );
    expect(find.text('This person sees no message.'), findsOneWidget);
    await tap(tester, find.widgetWithText(ActionChip, 'Sales, EU'));
    expect(find.text('This person sees "welcome_again".'), findsOneWidget);
  });

  testWidgets('the suggestions close once the text is one of them', (
    tester,
  ) async {
    await show(tester);
    await tap(tester, find.text('The app reports an event'));
    await tester.enterText(field('Event name'), 'order');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InkWell, 'order_done'), findsOneWidget);
    await tester.enterText(field('Event name'), 'order_done');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InkWell, 'order_done'), findsNothing);
    await tester.tap(find.text('Add event detail'));
    await tester.pumpAndSettle();
    expect(field('Detail name'), findsOneWidget);

    // A value that was filled in already still offers the others.
    await tap(tester, field('Phone system'));
    expect(find.widgetWithText(InkWell, 'ios'), findsOneWidget);
  });

  testWidgets('a detail of an event matters only for an event', (tester) async {
    await show(tester);
    await tap(tester, find.text('The app reports an event'));
    await tap(tester, find.text('Add event detail'));
    await tap(tester, find.text('Text'));
    await tap(tester, find.text('Number').last);
    expect(find.text('Correct the marked field first.'), findsOneWidget);
    await tap(tester, find.text('The app starts'));
    expect(find.text('This person sees "welcome".'), findsOneWidget);
    await tap(tester, find.text('The app reports an event'));
    expect(find.text('Correct the marked field first.'), findsOneWidget);
  });

  testWidgets('says that an image without an address shows nothing', (
    tester,
  ) async {
    await show(
      tester,
      list: [
        {
          'id': 'pic',
          'layout': 'image_only_modal',
          'variants': [
            {'content': <String, dynamic>{}},
          ],
        },
        messages[2],
      ],
    );
    expect(find.text('This person sees "welcome_again".'), findsOneWidget);
    expect(
      find.textContaining('It only shows an image, and it has none.'),
      findsOneWidget,
    );
  });

  testWidgets('Enter keeps what was typed', (tester) async {
    await show(tester);
    for (final platform in ['ios', 'io', 'web']) {
      await type(tester, 'Phone system', platform);
      expect(
        tester.widget<TextField>(field('Phone system')).controller!.text,
        platform,
      );
    }
  });

  testWidgets('a screen, chosen from the suggestions', (tester) async {
    await show(tester);
    await tap(tester, find.text('A screen opens'));
    expect(find.text('This person sees no message.'), findsOneWidget);
    await tap(tester, field('Screen path'));
    await tap(tester, find.text('/sale').last);
    await type(tester, 'Date and time', '2026-06-01 10:00');
    expect(find.text('This person sees "sale_screen".'), findsOneWidget);
    expect(find.text('It has one variant: "Sale".'), findsOneWidget);

    await type(tester, 'Date and time', '2026-04-01 10:00');
    expect(find.textContaining('It has not started yet.'), findsOneWidget);

    await type(tester, 'Date and time', 'tomorrow');
    expect(find.text('Write it like 2026-01-31 14:30.'), findsOneWidget);
    expect(find.text('Correct the marked field first.'), findsOneWidget);
  });

  testWidgets('an event with details', (tester) async {
    await show(tester);
    await tap(tester, find.text('The app reports an event'));
    await type(tester, 'Event name', 'order_done');
    expect(
      find.text(
        'Only shows when "items" is the number 3; this event has no "items".',
      ),
      findsOneWidget,
    );

    await tap(tester, find.text('Add event detail'));
    await type(tester, 'Detail name', 'items');
    await type(tester, 'Value', '3');
    expect(
      find.text(
        'Only shows when "items" is the number 3; this event has "3".',
      ),
      findsOneWidget,
    );

    await tap(tester, find.text('Text'));
    await tap(tester, find.text('Number').last);
    expect(find.text('This person sees "gold_order".'), findsOneWidget);

    await type(tester, 'Value', 'three');
    expect(find.text('Write a number, such as 5 or 2.5.'), findsOneWidget);
    expect(find.text('Correct the marked field first.'), findsOneWidget);

    await tap(tester, find.text('Number'));
    await tap(tester, find.text('True or false').last);
    await tap(tester, find.text('Value: true'));
    expect(find.textContaining('this event has false.'), findsOneWidget);

    await tap(tester, find.byTooltip('Remove this event detail'));
    expect(field('Detail name'), findsNothing);
    expect(find.textContaining('this event has no "items"'), findsOneWidget);
  });

  testWidgets('what this person saw before', (tester) async {
    await show(tester);
    await tap(tester, find.text("This person's history"));
    await type(tester, 'Times welcome was shown', '1');
    expect(find.text('This person sees "welcome".'), findsOneWidget);
    expect(
      find.text(
        'It has 2 variants. The phone keeps the variant this person saw first.',
      ),
      findsOneWidget,
    );
    await type(tester, 'Times welcome was shown', '2');
    expect(find.text('This person sees "welcome_again".'), findsOneWidget);
    expect(
      find.text('It may show 2 times; this person has seen it 2 times.'),
      findsOneWidget,
    );
    final closed = find.ancestor(
      of: find.text('Closed without tapping a button'),
      matching: find.byType(CheckboxListTile),
    );
    await tap(tester, closed.at(2));
    expect(find.text('This person sees no message.'), findsOneWidget);
  });

  testWidgets('picks a date with the calendar', (tester) async {
    await show(tester);
    await type(tester, 'Date and time', '2026-06-01 10:00');
    await tap(tester, find.byTooltip('Choose a date and time'));
    await tap(tester, find.text('15'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('OK'));
    expect(
      tester.widget<TextField>(field('Date and time')).controller!.text,
      '2026-06-15 10:00',
    );
  });

  testWidgets('follows new messages', (tester) async {
    await show(tester);
    await show(tester, list: [messages[2]]);
    expect(find.text('This person sees "welcome_again".'), findsOneWidget);
    await show(tester, list: []);
    expect(find.text('This person sees no message.'), findsOneWidget);
  });

  testWidgets('works with the keyboard alone', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(field('Screen path'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field('Screen path')).focusNode!.hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field('Screen path')).controller!.text,
      '/sale',
    );
  });

  for (final (name, size, scale) in [
    ('360 px phone', const Size(360, 740), 1.0),
    ('360 px phone with large text', const Size(360, 740), 2.0),
    ('tablet', const Size(800, 1000), 1.0),
    ('desktop', const Size(1440, 900), 1.0),
  ]) {
    testWidgets('fits on a $name', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester, size: size, textScale: scale);
      await tap(tester, find.text('The app reports an event'));
      await tap(tester, find.text('Add event detail'));
      await tap(tester, find.text("This person's history"));
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      semantics.dispose();
    });
  }
}
