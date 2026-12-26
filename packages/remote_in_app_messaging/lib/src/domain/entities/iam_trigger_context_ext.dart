import 'iam_trigger_context.dart';

/// Analytics-friendly views over [IamTriggerContext].
extension IamTriggerContextAnalytics on IamTriggerContext {
  /// Short stable name describing the trigger family.
  String get analyticsName => switch (this) {
    IamTriggerLaunch() => 'launch',
    IamTriggerRoute() => 'route',
    IamTriggerEvent() => 'event',
  };

  /// Trigger-specific target string: the route path for `route`, the event
  /// name for `event`, and an empty string for `launch`.
  String get analyticsTarget => switch (this) {
    IamTriggerLaunch() => '',
    IamTriggerRoute(:final String path) => path,
    IamTriggerEvent(:final String name) => name,
  };
}
