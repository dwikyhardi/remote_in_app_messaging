// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'iam_targeting_rule.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$IamTargetingRule {

 String get attribute; IamRuleOp get op;/// [IamRuleOp.atLeast] and [IamRuleOp.atMost] read the first one as a
/// number. [IamRuleOp.isSet] and [IamRuleOp.isNotSet] need none.
 List<String> get values;
/// Create a copy of IamTargetingRule
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$IamTargetingRuleCopyWith<IamTargetingRule> get copyWith => _$IamTargetingRuleCopyWithImpl<IamTargetingRule>(this as IamTargetingRule, _$identity);

  /// Serializes this IamTargetingRule to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is IamTargetingRule&&(identical(other.attribute, attribute) || other.attribute == attribute)&&(identical(other.op, op) || other.op == op)&&const DeepCollectionEquality().equals(other.values, values));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode => Object.hash(runtimeType,attribute,op,const DeepCollectionEquality().hash(values));

@override
String toString() {
  return 'IamTargetingRule(attribute: $attribute, op: $op, values: $values)';
}


}

/// @nodoc
abstract mixin class $IamTargetingRuleCopyWith<$Res>  {
  factory $IamTargetingRuleCopyWith(IamTargetingRule value, $Res Function(IamTargetingRule) _then) = _$IamTargetingRuleCopyWithImpl;
@useResult
$Res call({
 String attribute, IamRuleOp op, List<String> values
});




}
/// @nodoc
class _$IamTargetingRuleCopyWithImpl<$Res>
    implements $IamTargetingRuleCopyWith<$Res> {
  _$IamTargetingRuleCopyWithImpl(this._self, this._then);

  final IamTargetingRule _self;
  final $Res Function(IamTargetingRule) _then;

/// Create a copy of IamTargetingRule
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? attribute = null,Object? op = null,Object? values = null,}) {
  return _then(_self.copyWith(
attribute: null == attribute ? _self.attribute : attribute // ignore: cast_nullable_to_non_nullable
as String,op: null == op ? _self.op : op // ignore: cast_nullable_to_non_nullable
as IamRuleOp,values: null == values ? _self.values : values // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}

}


/// Adds pattern-matching-related methods to [IamTargetingRule].
extension IamTargetingRulePatterns on IamTargetingRule {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _IamTargetingRule value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _IamTargetingRule() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _IamTargetingRule value)  $default,){
final _that = this;
switch (_that) {
case _IamTargetingRule():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _IamTargetingRule value)?  $default,){
final _that = this;
switch (_that) {
case _IamTargetingRule() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String attribute,  IamRuleOp op,  List<String> values)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _IamTargetingRule() when $default != null:
return $default(_that.attribute,_that.op,_that.values);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String attribute,  IamRuleOp op,  List<String> values)  $default,) {final _that = this;
switch (_that) {
case _IamTargetingRule():
return $default(_that.attribute,_that.op,_that.values);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String attribute,  IamRuleOp op,  List<String> values)?  $default,) {final _that = this;
switch (_that) {
case _IamTargetingRule() when $default != null:
return $default(_that.attribute,_that.op,_that.values);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _IamTargetingRule implements IamTargetingRule {
  const _IamTargetingRule({this.attribute = '', this.op = IamRuleOp.anyOf, final  List<String> values = const <String>[]}): _values = values;
  factory _IamTargetingRule.fromJson(Map<String, dynamic> json) => _$IamTargetingRuleFromJson(json);

@override@JsonKey() final  String attribute;
@override@JsonKey() final  IamRuleOp op;
/// [IamRuleOp.atLeast] and [IamRuleOp.atMost] read the first one as a
/// number. [IamRuleOp.isSet] and [IamRuleOp.isNotSet] need none.
 final  List<String> _values;
/// [IamRuleOp.atLeast] and [IamRuleOp.atMost] read the first one as a
/// number. [IamRuleOp.isSet] and [IamRuleOp.isNotSet] need none.
@override@JsonKey() List<String> get values {
  if (_values is EqualUnmodifiableListView) return _values;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_values);
}


/// Create a copy of IamTargetingRule
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$IamTargetingRuleCopyWith<_IamTargetingRule> get copyWith => __$IamTargetingRuleCopyWithImpl<_IamTargetingRule>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$IamTargetingRuleToJson(this, );
}

@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is _IamTargetingRule&&(identical(other.attribute, attribute) || other.attribute == attribute)&&(identical(other.op, op) || other.op == op)&&const DeepCollectionEquality().equals(other._values, _values));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode => Object.hash(runtimeType,attribute,op,const DeepCollectionEquality().hash(_values));

@override
String toString() {
  return 'IamTargetingRule(attribute: $attribute, op: $op, values: $values)';
}


}

/// @nodoc
abstract mixin class _$IamTargetingRuleCopyWith<$Res> implements $IamTargetingRuleCopyWith<$Res> {
  factory _$IamTargetingRuleCopyWith(_IamTargetingRule value, $Res Function(_IamTargetingRule) _then) = __$IamTargetingRuleCopyWithImpl;
@override @useResult
$Res call({
 String attribute, IamRuleOp op, List<String> values
});




}
/// @nodoc
class __$IamTargetingRuleCopyWithImpl<$Res>
    implements _$IamTargetingRuleCopyWith<$Res> {
  __$IamTargetingRuleCopyWithImpl(this._self, this._then);

  final _IamTargetingRule _self;
  final $Res Function(_IamTargetingRule) _then;

/// Create a copy of IamTargetingRule
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? attribute = null,Object? op = null,Object? values = null,}) {
  return _then(_IamTargetingRule(
attribute: null == attribute ? _self.attribute : attribute // ignore: cast_nullable_to_non_nullable
as String,op: null == op ? _self.op : op // ignore: cast_nullable_to_non_nullable
as IamRuleOp,values: null == values ? _self._values : values // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

// dart format on
