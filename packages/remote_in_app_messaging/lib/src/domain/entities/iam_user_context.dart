import 'package:freezed_annotation/freezed_annotation.dart';

part 'iam_user_context.freezed.dart';

/// Runtime user + device/app context used to evaluate targeting rules.
///
/// Built by the host app (see `IamHostBindings.currentUser`).
@freezed
abstract class IamUserContext with _$IamUserContext {
  const factory IamUserContext({
    @Default('') String userId,
    @Default('') String platform, // 'android' | 'ios'
    @Default('') String env, // 'production' | 'development' | ...
    @Default('0.0.0') String appVersion,
    String? organizationId,
    @Default(<String>[]) List<String> roles,

    /// Anything else messages may target, under names of your own: texts,
    /// numbers, booleans, or lists of these. See `IamTargeting.rules`.
    @Default(<String, Object?>{}) Map<String, Object?> attributes,
  }) = _IamUserContext;
}
