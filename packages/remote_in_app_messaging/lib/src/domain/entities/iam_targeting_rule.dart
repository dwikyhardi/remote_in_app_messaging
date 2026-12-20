import 'package:freezed_annotation/freezed_annotation.dart';

import 'iam_enums.dart';

part 'iam_targeting_rule.freezed.dart';
part 'iam_targeting_rule.g.dart';

/// A condition on something the host app reports about the user in
/// `IamUserContext.attributes`.
@freezed
abstract class IamTargetingRule with _$IamTargetingRule {
  const factory IamTargetingRule({
    @Default('') String attribute,
    @Default(IamRuleOp.anyOf) IamRuleOp op,

    /// [IamRuleOp.atLeast] and [IamRuleOp.atMost] read the first one as a
    /// number. [IamRuleOp.isSet] and [IamRuleOp.isNotSet] need none.
    @Default(<String>[]) List<String> values,
  }) = _IamTargetingRule;

  factory IamTargetingRule.fromJson(Map<String, dynamic> json) =>
      _$IamTargetingRuleFromJson(json);
}
