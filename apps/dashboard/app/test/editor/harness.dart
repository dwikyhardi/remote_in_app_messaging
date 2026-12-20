import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iam_dashboard_app/editor/message_editor.dart';
import 'package:iam_dashboard_app/editor/raw_json.dart';
import 'package:iam_dashboard_app/preview/phone_preview.dart';
import 'package:iam_dashboard_app/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The parts of the form that are closed at first.
const parts = [
  'Layout and background',
  'Title text',
  'Text below the title',
  'Image',
  'Close button',
  'Every button',
  'First button',
  'Second button',
  'First button, when it has no look of its own',
  'Second button, when it has no look of its own',
  'Advanced: the message as JSON',
];

Map<String, dynamic> sampleMessage([Map<String, dynamic> more = const {}]) => {
  'id': 'a',
  'variants': [
    {
      'weight': 50,
      'content': {
        'title': 'Hello',
        'primaryCta': {'label': 'OK', 'action': 'close'},
      },
    },
  ],
  ...more,
};

/// An editor on a page of a dashboard with the real preview next to it.
class EditorHarness {
  EditorHarness(this.tester);

  final WidgetTester tester;
  final saved = <Map<String, dynamic>>[];
  int closed = 0;
  Future<void> Function() onSave = () async {};
  late PreviewController preview;

  Future<void> open(
    Map<String, dynamic> initial, {
    Size size = const Size(1400, 900),
    double textScale = 1,
    Set<String> takenIds = const {},
    Set<String> publishedIds = const {},
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    WidgetController.hitTestWarningShouldBeFatal = true;
    saved.clear();
    closed = 0;
    final controller = preview = PreviewController();
    addTearDown(controller.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        navigatorKey: navigator,
        theme: dashboardTheme(Brightness.light),
        builder: (_, child) =>
            PreviewHost(controller: controller, child: child!),
        home: const Scaffold(body: Text('List of messages')),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: MessageEditor(
            initial: initial,
            takenIds: takenIds,
            publishedIds: publishedIds,
            preview: controller,
            onSave: (json) async {
              await onSave();
              saved.add(json);
            },
            onClose: () {
              closed++;
              navigator.currentState!.pop();
            },
          ),
        ),
      ),
    );
    await settle();
  }

  /// Enough for a page, a menu or the typing pause of the preview. Never
  /// waits for the end of all animations: a loading picture has none.
  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
  }

  /// Waits for the form to stand still. Flutter ignores taps while it scrolls,
  /// which it also does to show the cursor of a field.
  Future<void> stopScrolling() async {
    await tester.pump();
    final form = find.descendant(
      of: find.byType(MessageEditor),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(form.first).position;
    for (var i = 0; position.isScrollingNotifier.value; i++) {
      if (i == 50) fail('The form never stops scrolling.');
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder at(String path) => find.byKey(ValueKey(path));

  Finder inside(String path, Finder finder) =>
      find.descendant(of: at(path), matching: finder);

  Finder menu(String path) =>
      inside(path, find.byWidgetPredicate((w) => w is DropdownButton));

  Future<void> press(Finder finder) async {
    await stopScrolling();
    await tester.ensureVisible(finder);
    await stopScrolling();
    await tester.tap(finder);
    await settle();
  }

  Future<void> enter(String path, String text) async {
    await tester.enterText(inside(path, find.byType(EditableText)), text);
    await tester.pump();
  }

  Future<void> choose(String path, String label) async {
    await press(menu(path));
    await tester.tap(find.text(label).last);
    await settle();
  }

  Future<void> save() async {
    await tester.tap(find.text('Save draft'));
    await settle();
  }

  /// Opens or closes a part of the form, which has no animation to wait for.
  Future<void> togglePart(String name) async {
    final title = find.byKey(ValueKey('part $name'));
    await stopScrolling();
    await tester.ensureVisible(title);
    await stopScrolling();
    await tester.tap(title);
    await tester.pump();
  }
}

/// Opens and saves every message of [file] without a change, and expects it
/// back as it was.
void testKeepsFile(File file) {
  final name = file.uri.pathSegments.last;
  testWidgets('saving $name without a change keeps it', (tester) async {
    final editor = EditorHarness(tester);
    final document = jsonDecode(file.readAsStringSync());
    final messages = document is Map ? document['messages'] : document;
    for (final message
        in (messages as List).whereType<Map<String, dynamic>>()) {
      final id = message['id'];
      await editor.open(message);
      final variants = message['variants'];
      final hasLook = variants is List && variants.isNotEmpty;
      for (final part in hasLook ? parts : [parts.last]) {
        await editor.togglePart(part);
        expect(tester.takeException(), isNull, reason: '$id: $part');
        await editor.togglePart(part);
      }
      await editor.save();
      if (id is! String || id.isEmpty) {
        expect(editor.saved, isEmpty);
        continue;
      }
      expect(editor.closed, 1, reason: id);
      expect(
        jsonText(editor.saved.single),
        jsonText(message),
        reason: id,
      );
    }
  });
}
