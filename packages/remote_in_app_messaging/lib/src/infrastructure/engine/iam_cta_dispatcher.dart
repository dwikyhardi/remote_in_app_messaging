import '../../domain/entities/iam_cta.dart';
import '../../domain/entities/iam_enums.dart';
import '../../domain/iam_address.dart';
import '../../domain/iam_host_bindings.dart';

/// Outcome of a CTA dispatch.
///
/// The coordinator forwards [invalidPath] back to analytics as
/// `iam_cta_invalid_path`; everything else is `success`.
enum IamCtaResult { success, invalidPath }

/// Parameters threaded through every action handler.
class IamCtaActionParams {
  const IamCtaActionParams({required this.cta});

  final IamCta cta;
}

/// Translates a tapped [IamCta] into a side effect on the host (open deep
/// link, open external URL, or no-op for `close`).
class IamCtaDispatcher {
  IamCtaDispatcher({required IamHostBindings bindings}) : _bindings = bindings;

  final IamHostBindings _bindings;

  /// Dispatches `params.cta`.
  Future<IamCtaResult> dispatch(IamCtaActionParams params) async {
    switch (params.cta.action) {
      case IamActionType.close:
        return IamCtaResult.success;
      case IamActionType.deepLink:
        return _dispatchUrlAction(_bindings.openDeepLink, params);
      case IamActionType.externalUrl:
        return _dispatchUrlAction(_bindings.openExternalUrl, params);
    }
  }

  Future<IamCtaResult> _dispatchUrlAction(
    Future<bool> Function(String) opener,
    IamCtaActionParams params,
  ) async {
    final url = params.cta.url;
    // Never handed to the host: such an address could run code or read files.
    if (url == null || url.isEmpty || isUnsafeAddress(url)) {
      return IamCtaResult.invalidPath;
    }
    try {
      final ok = await opener(url);
      return ok ? IamCtaResult.success : IamCtaResult.invalidPath;
    } catch (e, st) {
      _bindings.logError(e, st, 'IamCtaDispatcher: opening $url');
      return IamCtaResult.invalidPath;
    }
  }
}
