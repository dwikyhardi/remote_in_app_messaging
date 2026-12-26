import '../../domain/entities/iam_message_state.dart';
import '../../domain/entities/iam_variant.dart';
import '../../domain/entities/in_app_message.dart';
import '../util/stable_hash.dart';

extension IamVariantWeightExt on IamVariant {
  /// Effective weight used for variant selection. Negative or zero weights
  /// drop the variant from the bucket distribution.
  int get normalizedWeight => weight > 0 ? weight : 0;
}

/// Pure variant selection logic, lifted out of `InAppMessagingEngine`.
///
/// Determinism contract:
/// - If the message already has a sticky variant in [IamMessageState], return
///   that index unchanged.
/// - Otherwise compute a stable bucket from `userId|messageId` and pick the
///   first variant whose cumulative weight covers the bucket.
///
/// Returns `null` when there is nothing to pick: no variants, or no sticky one
/// and all weights are zero.
class IamVariantPicker {
  const IamVariantPicker();

  IamVariantPickResult? pick({
    required InAppMessage message,
    required String userId,
    required IamMessageState state,
  }) {
    final sticky = state.stickyVariantIndex;
    if (sticky != null && sticky >= 0 && sticky < message.variants.length) {
      return IamVariantPickResult(index: sticky, sticky: true);
    }

    final totalWeight = message.variants.fold<int>(
      0,
      (int sum, IamVariant v) => sum + v.normalizedWeight,
    );
    if (totalWeight <= 0) return null;

    // Spread, or a person's variant of one message tells the one of another.
    final bucket =
        spreadHash(stableHash('$userId|${message.id}')) % totalWeight;
    var acc = 0;
    for (var i = 0; i < message.variants.length; i++) {
      acc += message.variants[i].normalizedWeight;
      if (bucket < acc) return IamVariantPickResult(index: i, sticky: false);
    }
    return const IamVariantPickResult(index: 0, sticky: false);
  }
}

/// Result of [IamVariantPicker.pick]: the chosen index plus a flag that tells
/// the engine whether the pick came from sticky persistence (no need to
/// re-write the store) or from a fresh roll (must persist).
class IamVariantPickResult {
  const IamVariantPickResult({required this.index, required this.sticky});

  final int index;
  final bool sticky;
}
