import 'package:flutter_test/flutter_test.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

InAppMessage _msg(List<IamVariant> variants) => InAppMessage(
  id: 'm',
  variants: variants,
);

final Matcher _half = closeTo(0.5, 0.05);

void main() {
  group('IamVariantPicker', () {
    const picker = IamVariantPicker();

    test('returns null on empty variants', () {
      final res = picker.pick(
        message: _msg(<IamVariant>[]),
        userId: 'u',
        state: const IamMessageState(),
      );
      expect(res, isNull);
    });

    test('returns sticky index when state holds one in range', () {
      final res = picker.pick(
        message: _msg(<IamVariant>[
          const IamVariant(weight: 10),
          const IamVariant(weight: 20),
        ]),
        userId: 'u',
        state: const IamMessageState(stickyVariantIndex: 1),
      );
      expect(res!.index, 1);
      expect(res.sticky, true);
    });

    test('falls through when sticky index is out of range', () {
      final res = picker.pick(
        message: _msg(<IamVariant>[const IamVariant()]),
        userId: 'u',
        state: const IamMessageState(stickyVariantIndex: 99),
      );
      expect(res!.sticky, false);
      expect(res.index, 0);
    });

    test('hash is deterministic across picks for the same key pair', () {
      final m = _msg(<IamVariant>[
        const IamVariant(),
        const IamVariant(),
        const IamVariant(),
      ]);
      final a = picker.pick(
        message: m,
        userId: 'user-42',
        state: const IamMessageState(),
      )!;
      final b = picker.pick(
        message: m,
        userId: 'user-42',
        state: const IamMessageState(),
      )!;
      expect(a.index, b.index);
    });
  });

  // JavaScript rounds whole numbers above 2^53, so this only proves the web
  // with: fvm flutter test --platform chrome test/variant_picker_test.dart
  test('the variant follows the exact hash on every platform', () {
    BigInt fnv1a(String input) {
      var hash = BigInt.from(0x811C9DC5);
      for (final unit in input.codeUnits) {
        hash = (hash ^ BigInt.from(unit)) * BigInt.from(0x01000193);
        hash = hash.toUnsigned(32);
      }
      return hash;
    }

    // The last step of MurmurHash3.
    BigInt spread(BigInt input) {
      var hash = input ^ (input >> 16);
      hash = (hash * BigInt.from(0x85EBCA6B)).toUnsigned(32);
      hash = hash ^ (hash >> 13);
      hash = (hash * BigInt.from(0xC2B2AE35)).toUnsigned(32);
      return hash ^ (hash >> 16);
    }

    expect(fnv1a('foobar'), BigInt.from(0xBF9CF968));
    expect(spread(BigInt.one), BigInt.from(0x514E28B7));
    final message = _msg(List<IamVariant>.filled(997, const IamVariant()));
    for (var i = 0; i < 200; i++) {
      final pick = const IamVariantPicker().pick(
        message: message,
        userId: 'user-$i-é-界',
        state: const IamMessageState(),
      )!;
      final hash = spread(fnv1a('user-$i-é-界|m'));
      expect(pick.index, (hash % BigInt.from(997)).toInt());
    }
  });

  for (final weight in [1, 100]) {
    test('the variant of one message says nothing about another one, weights '
        '$weight and $weight', () {
      const users = 4000;
      List<int> picks(String id) => [
        for (var i = 0; i < users; i++)
          const IamVariantPicker()
              .pick(
                message: InAppMessage(
                  id: id,
                  variants: List.filled(2, IamVariant(weight: weight)),
                ),
                userId: 'user_$i',
                state: const IamMessageState(),
              )!
              .index,
      ];

      final all = [for (var i = 0; i < 6; i++) picks('promo_$i')];
      for (final (i, a) in all.indexed) {
        expect(a.where((index) => index == 0).length / users, _half);
        for (final b in all.skip(i + 1)) {
          final same = [
            for (var u = 0; u < users; u++)
              if (a[u] == b[u]) u,
          ];
          expect(same.length / users, _half);
        }
      }
    });
  }

  group('IamVariantWeightExt.normalizedWeight', () {
    test('clamps negative + zero', () {
      expect(const IamVariant(weight: -1).normalizedWeight, 0);
      expect(const IamVariant(weight: 0).normalizedWeight, 0);
      expect(const IamVariant(weight: 5).normalizedWeight, 5);
    });
  });
}
