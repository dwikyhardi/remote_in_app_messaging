import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:test/test.dart';

/// Changes as `path: before > after`.
List<String> show(List<JsonChange> changes) => changes.map((c) {
  final before = c.added ? 'nothing' : c.before;
  final after = c.removed ? 'nothing' : c.after;
  return '${c.path}: $before > $after';
}).toList();

void main() {
  test('jsonEquals', () {
    expect(jsonEquals({'a': 1, 'b': 2}, {'b': 2.0, 'a': 1}), isTrue);
    expect(jsonEquals([1, 2], [2, 1]), isFalse);
    expect(jsonEquals({'a': null}, <String, dynamic>{}), isFalse);
    expect(jsonEquals({'a': null}, {'b': null}), isFalse);
    expect(jsonEquals({'a': []}, {'a': <String, dynamic>{}}), isFalse);
    expect(jsonEquals(null, null), isTrue);
    expect(jsonEquals(1, '1'), isFalse);
  });

  test('diffJson names every changed place', () {
    final changes = diffJson(
      {
        'id': 'a',
        'gone': null,
        'weight': 1,
        'variants': [
          {
            'content': {'title': 'Old', 'body': 'Same'},
          },
          {'weight': 2},
        ],
        'list': ['a'],
        'shape': {'a': 1},
      },
      {
        'id': 'a',
        'weight': 1.0,
        'variants': [
          {
            'content': {'title': 'New', 'body': 'Same'},
          },
        ],
        'list': ['a', null],
        'shape': [1],
        'extra': true,
      },
    );
    expect(show(changes), [
      'gone: null > nothing',
      'variants[0].content.title: Old > New',
      'variants[1]: {weight: 2} > nothing',
      'list[1]: nothing > null',
      'shape: {a: 1} > [1]',
      'extra: nothing > true',
    ]);
  });

  group('diffDocuments', () {
    Map<String, dynamic> document(List<Object?> messages, {int version = 1}) =>
        {'version': version, 'messages': messages};
    const a = {'id': 'a', 'enabled': true};
    const b = {'id': 'b'};

    test('same content', () {
      expect(diffDocuments(document([a, b]), document([a, b])).isEmpty, isTrue);
      expect(diffDocuments([a], [a]).isEmpty, isTrue);
    });

    test('added, removed, changed and settings', () {
      final diff = diffDocuments(
        document([a, b]),
        document([
          {'id': 'c'},
          {'id': 'a', 'enabled': false},
        ], version: 2),
      );
      expect(diff.added, ['c']);
      expect(diff.removed, ['b']);
      expect(show(diff.changed['a']!), ['enabled: true > false']);
      expect(diff.reordered, isFalse);
      expect(show(diff.settings), ['version: 1 > 2']);
      expect(diff.isEmpty, isFalse);
    });

    test('new order', () {
      final diff = diffDocuments(document([a, b]), document([b, a]));
      expect(diff.reordered, isTrue);
      expect(diff.changed, isEmpty);
    });

    test('first publish', () {
      expect(diffDocuments(null, document([])).isEmpty, isTrue);
      expect(diffDocuments(null, <Object?>[]).isEmpty, isTrue);
      final diff = diffDocuments(null, document([a]));
      expect(diff.added, ['a']);
      expect(diff.settings, isEmpty);
    });

    test('a bare list has no settings', () {
      final diff = diffDocuments([a], document([a]));
      expect(show(diff.settings), [': null > {version: 1}']);
    });

    test('entries without an id of their own still count', () {
      final diff = diffDocuments([a, a, 5], [a, b, 6]);
      expect(diff.added, ['b']);
      expect(diff.removed, ['messages[1]']);
      expect(show(diff.changed['messages[2]']!), [': 5 > 6']);
    });
  });
}
