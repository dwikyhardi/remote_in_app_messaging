import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:http/http.dart' as http;
import 'package:iam_dashboard_shared/iam_dashboard_shared.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import 'placeholder_assets.dart';

const _renderers = <IamLayout, IamRenderer>{
  IamLayout.modal: ModalIamRenderer(),
  IamLayout.bottomSheet: BottomSheetIamRenderer(),
  IamLayout.fullscreen: FullscreenIamRenderer(),
  IamLayout.imageOnlyModal: ImageOnlyModalIamRenderer(),
};

const _drawingFailed =
    'This message cannot be drawn with these style values. Undo your last '
    'change under "Look", or clear values you are not sure about.';

/// One instance for the whole app: cached pictures belong to their bundle.
final _assets = PlaceholderAssets();

/// A phone that shows variant [variant] of the raw [message] the way the
/// package does, with a few words about what the phone cannot show.
class PhonePanel extends StatefulWidget {
  const PhonePanel({
    required this.message,
    required this.variant,
    this.onBack,
    @visibleForTesting this.renderers = _renderers,
    super.key,
  });

  final Map<String, dynamic> message;
  final int variant;

  /// Closes the panel when it covers the page.
  final VoidCallback? onBack;

  final Map<IamLayout, IamRenderer> renderers;

  @override
  State<PhonePanel> createState() => _PhonePanelState();
}

typedef _Shown = ({IamLayout layout, bool closeButton, IamContent content});

class _PhonePanelState extends State<PhonePanel> {
  static const _large = Size(390, 844);
  static const _small = Size(360, 640);

  final _navigator = GlobalKey<NavigatorState>();
  final _routes = _MessageRoutes();
  Timer? _typing;

  bool _isSmall = false;
  bool _isDark = false;

  _Shown? _shown;

  /// Why there is no phone to show, in plain sentences.
  List<String>? _instead;

  /// Grows with every opened message, so an older one is ignored.
  int _turn = 0;
  bool _closed = false;
  String? _tapped;

  String? _imageUrl;
  String? _imageNote;
  ImageStream? _image;
  late final _imageListener = ImageStreamListener(
    (image, _) => image.dispose(),
    onError: (_, _) => _imageFailed(_imageUrl),
  );

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(PhonePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message == oldWidget.message &&
        widget.variant == oldWidget.variant) {
      return;
    }
    _typing?.cancel();
    _typing = Timer(
      const Duration(milliseconds: 150),
      () => setState(_read),
    );
  }

  @override
  void dispose() {
    _typing?.cancel();
    _image?.removeListener(_imageListener);
    super.dispose();
  }

  void _read() {
    final (shown, instead) = _parse(widget.message, widget.variant);
    final changed = shown != _shown;
    // A message that could not be drawn stays that way until it changes.
    if (!changed && (_instead?.contains(_drawingFailed) ?? false)) return;
    final isBack = _instead != null && instead == null;
    _instead = instead;
    if (!changed && !isBack) return;
    _shown = shown;
    _closed = false;
    _tapped = null;
    _watchImage(shown?.content.imageUrl);
    if (_instead == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _open());
    }
  }

  Future<void> _open() async {
    final navigator = _navigator.currentState;
    final shown = _shown;
    if (!mounted || navigator == null || shown == null) return;
    final turn = ++_turn;
    // The routes of a phone that was taken away are gone with it.
    final older = [..._routes.open.where((r) => r.navigator == navigator)];
    _routes.open.clear();
    _routes.open.addAll(older);
    final result = widget.renderers[shown.layout]!.show(
      context: navigator.context,
      content: shown.content,
      showCloseButton: shown.closeButton,
    );
    older.forEach(navigator.removeRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && turn == _turn && _routes.isBroken) _cannotDraw();
    });
    try {
      final tapped = (await result).cta;
      if (!mounted || turn != _turn) return;
      setState(() {
        _closed = tapped == null;
        _tapped = tapped == null ? null : _wouldDo(tapped);
      });
      if (tapped != null) unawaited(_open());
    } on Object {
      if (mounted && turn == _turn) _cannotDraw();
    }
  }

  void _cannotDraw() => setState(() {
    _turn++;
    _instead = const [_drawingFailed];
  });

  String _wouldDo(IamCta button) {
    if (button.action == IamActionType.close) {
      return 'Would close the message.';
    }
    final url = button.url ?? '';
    return url.isEmpty
        ? 'Would open nothing: this button has no address.'
        : 'Would open: $url';
  }

  void _watchImage(String? url) {
    if (url == _imageUrl) return;
    _image?.removeListener(_imageListener);
    _image = null;
    _imageUrl = url;
    _imageNote = null;
    if (url == null || url.isEmpty) return;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      _imageNote =
          'This picture is a file inside your app, so the preview shows a grey '
          'box. Its real size can differ.';
    } else if (url.toLowerCase().endsWith('.svg')) {
      unawaited(_checkSvg(url));
    } else {
      // The same request the package makes, so this does not load it twice.
      _image = NetworkImage(url).resolve(ImageConfiguration.empty)
        ..addListener(_imageListener);
    }
  }

  Future<void> _checkSvg(String url) async {
    try {
      final answer = await http.get(Uri.parse(url));
      if (answer.statusCode != 200) _imageFailed(url);
    } on Exception {
      _imageFailed(url);
    }
  }

  void _imageFailed(String? url) {
    if (!mounted || url != _imageUrl) return;
    setState(() {
      _imageNote =
          'The preview could not load this picture. Check the address. If it '
          'is right, the website that hosts it probably does not let browsers '
          'load it from other websites (CORS). Phones do not have this limit.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fonts = _instead == null ? _fonts(widget.message) : const <String>{};
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text('Preview', style: theme.textTheme.titleMedium),
                  ),
                  if (widget.onBack != null)
                    FilledButton.tonal(
                      autofocus: true,
                      onPressed: widget.onBack,
                      child: const Text('Back to the form'),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Small phone'),
                    selected: _isSmall,
                    onSelected: (value) => setState(() => _isSmall = value),
                  ),
                  FilterChip(
                    label: const Text('Dark mode'),
                    selected: _isDark,
                    onSelected: (value) => setState(() => _isDark = value),
                  ),
                ],
              ),
              if (_instead case final instead?)
                Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [for (final line in instead) Text(line)],
                  ),
                )
              else ...[
                SizedBox(
                  height: max(320, constraints.maxHeight - 260),
                  child: _phone(context),
                ),
                if (_closed)
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(liveRegion: true, child: const Text('Closed')),
                      TextButton(
                        onPressed: () {
                          setState(() => _closed = false);
                          unawaited(_open());
                        },
                        child: const Text('Show again'),
                      ),
                    ],
                  ),
                if (_tapped case final tapped?)
                  Semantics(liveRegion: true, child: Text(tapped)),
                if (_imageNote case final note?) Text(note),
                if (fonts.isNotEmpty)
                  Text(
                    'The font ${fonts.map((f) => '"$f"').join(', ')} is part '
                    'of your app. The preview uses the default font instead.',
                  ),
                Text(
                  'Colors and text styles you leave empty come from your '
                  "app's own theme, so they can look different on a phone.",
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _phone(BuildContext context) {
    final size = _isSmall ? _small : _large;
    final colors = Theme.of(context).colorScheme;
    // A picture, not a part of the page: it never takes the keyboard from the
    // form, and a screen reader is not interrupted on every change.
    return Semantics(
      container: true,
      image: true,
      label: 'Picture of the message on a phone',
      child: ExcludeSemantics(
        child: ExcludeFocus(
          child: FittedBox(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.outline,
                borderRadius: BorderRadius.circular(36),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: SizedBox.fromSize(
                    size: size,
                    child: MediaQuery(
                      data: MediaQueryData(
                        size: size,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(
                          context,
                        ),
                        platformBrightness: _isDark
                            ? Brightness.dark
                            : Brightness.light,
                      ),
                      child: _phoneApp(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _phoneApp() => DefaultAssetBundle(
    bundle: _assets,
    child: MaterialApp(
      // Null keeps the dashboard's own browser tab title.
      title: null,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: _isDark ? Brightness.dark : Brightness.light,
        platform: TargetPlatform.android,
      ),
      scrollBehavior: const _TouchScrolling(),
      onNavigationNotification: (_) => true,
      // A Navigator of our own, because the one in MaterialApp changes the
      // browser's address and takes the keyboard focus.
      builder: (context, _) => Navigator(
        key: _navigator,
        requestFocus: false,
        observers: [_routes],
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (context) => const _AppScreen(),
        ),
      ),
    ),
  );
}

/// The open messages of the phone. Shows them without their entrance
/// animation, which would replay on every key press.
class _MessageRoutes extends NavigatorObserver {
  final open = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return;
    open.add(route);
    if (route is TransitionRoute) {
      // ignore: invalid_use_of_protected_member
      route.controller?.value = 1;
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      open.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      open.remove(route);

  /// Whether Flutter failed to build or lay out the message on top.
  bool get isBroken {
    final route = open.lastOrNull;
    final top = route is ModalRoute ? route.subtreeContext : null;
    return top is Element && _hasFailed(top);
  }

  bool _hasFailed(Element element) {
    if (element.widget is ErrorWidget) return true;
    if (element is RenderObjectElement) {
      final box = element.renderObject;
      if (box is RenderBox && !box.hasSize) return true;
    }
    var failed = false;
    element.visitChildren((child) => failed = failed || _hasFailed(child));
    return failed;
  }
}

/// Lets a mouse drag the page, as a finger does on a phone.
class _TouchScrolling extends MaterialScrollBehavior {
  const _TouchScrolling();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

class _AppScreen extends StatelessWidget {
  const _AppScreen();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Your app')),
    body: const SizedBox.expand(),
  );
}

/// What to show, or the sentences to show instead.
(_Shown?, List<String>?) _parse(Map<String, dynamic> raw, int variant) {
  final message = const InAppMessagesParser().parseMap([raw]).firstOrNull;
  if (message == null) {
    final reasons = [
      for (final issue in checkMessage(raw))
        if (issue.level == IssueLevel.error) issue.message,
    ];
    return (null, ['The app would skip this message.', ...reasons]);
  }
  if (variant < 0 || variant >= message.variants.length) {
    return (null, ['This message has no content yet, so nothing shows.']);
  }
  final content = message.variants[variant].content;
  if (message.layout == IamLayout.imageOnlyModal &&
      (content.imageUrl ?? '').isEmpty) {
    return (
      null,
      ['This layout shows only an image, and no image is set. Nothing shows.'],
    );
  }
  final shown = (
    layout: message.layout,
    closeButton: message.showCloseButton,
    content: content,
  );
  final problems = [
    for (final issue in checkMessage(raw))
      if (_breaksDrawing.contains(issue.code) &&
          issue.path.startsWith('variants[$variant].'))
        issue.message,
    if (_isTooLarge(
      _contentType,
      (raw['variants'] as List)[variant]['content'],
    ))
      'A size above $_largest is too large to draw.',
  ];
  return (shown, problems.isEmpty ? null : problems);
}

/// Codes of problems that make Flutter fail with an error.
const _breaksDrawing = {'number_negative'};

/// Far larger than any phone, and small enough not to freeze the browser.
const _largest = 10000;

final FieldType _contentType =
    (messageFields.fields['variants']! as ObjectListType)
        .item
        .fields['content']!;

/// Looks only at the numbers the package reads.
bool _isTooLarge(FieldType type, Object? value) => switch (type) {
  NumberType() => value is num && value.abs() > _largest,
  ObjectType(:final fields) =>
    value is Map &&
        fields.entries.any((f) => _isTooLarge(f.value, value[f.key])),
  _ => false,
};

Set<String> _fonts(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => {
    if (map['fontFamily'] case final String font when font.isNotEmpty) font,
    for (final child in map.values) ..._fonts(child),
  },
  final List<dynamic> list => {for (final child in list) ..._fonts(child)},
  _ => const {},
};
