// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'iam_targeting_rule.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_IamTargetingRule _$IamTargetingRuleFromJson(
  Map<String, dynamic> json,
) => _IamTargetingRule(
  attribute: json['attribute'] as String? ?? '',
  op: $enumDecodeNullable(_$IamRuleOpEnumMap, json['op']) ?? IamRuleOp.anyOf,
  values:
      (json['values'] as List<dynamic>?)?.map((e) => e as String).toList() ??
      const <String>[],
);

Map<String, dynamic> _$IamTargetingRuleToJson(_IamTargetingRule instance) =>
    <String, dynamic>{
      'attribute': instance.attribute,
      'op': _$IamRuleOpEnumMap[instance.op]!,
      'values': instance.values,
    };

const _$IamRuleOpEnumMap = {
  IamRuleOp.anyOf: 'any_of',
  IamRuleOp.noneOf: 'none_of',
  IamRuleOp.atLeast: 'at_least',
  IamRuleOp.atMost: 'at_most',
  IamRuleOp.isSet: 'is_set',
  IamRuleOp.isNotSet: 'is_not_set',
};
