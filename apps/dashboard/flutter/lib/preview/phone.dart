import 'dart:async';
import 'dart:convert';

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

/// What the page shows around the phone, in plain sentences. It writes them
/// itself, so that they are part of the page and not a picture.
typedef PhoneFacts = ({
  /// Why there is no phone, in place of it.
  List<String>? instead,

  /// The message was closed, and can be shown again.
  bool isClosed,

  /// What the last tapped button would do.
  String? tapped,

  /// What the phone cannot show as the app would.
  List<String> notes,
});

/// A phone that shows variant [variant] of the raw [message] the way the
/// package does. It tells [onFacts] what the page should say about it.
class Phone extends StatefulWidget {
  const Phone({
    required this.message,
    required this.variant,
    required this.onFacts,
    this.isSmall = false,
    this.isDark = false,
    this.again = 0,
    @visibleForTesting this.renderers = _renderers,
    super.key,
  });

  final Map<String, dynamic> message;
  final int variant;
  final bool isSmall;
  final bool isDark;

  /// Grows each time the page asks to show a closed message again.
  final int again;

  final ValueChanged<PhoneFacts> onFacts;

  final Map<IamLayout, IamRenderer> renderers;

  @override
  State<Phone> createState() => _PhoneState();
}

typedef _Shown = ({IamLayout layout, bool closeButton, IamContent content});

class _PhoneState extends State<Phone> {
  static const _large = Size(390, 844);
  static const _small = Size(360, 640);

  final _navigator = GlobalKey<NavigatorState>();
  final _routes = _MessageRoutes();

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

  String? _told;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(Phone oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.again != oldWidget.again && _closed) {
      _closed = false;
      unawaited(_open());
    }
    // The page sends a new message only after typing stops.
    if (widget.message != oldWidget.message ||
        widget.variant != oldWidget.variant) {
      _read();
    }
  }

  @override
  void dispose() {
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
    } else if (RegExp(r'\.svg($|[?#])', caseSensitive: false).hasMatch(url)) {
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

  /// Tells the page after the frame, and only when something changed.
  void _tell() {
    final fonts = _instead == null ? _fonts(widget.message) : const <String>{};
    final fontNote = fonts.isEmpty
        ? null
        : 'The font ${fonts.map((f) => '"$f"').join(', ')} is part of your '
              'app. The preview uses the default font instead.';
    final facts = (
      instead: _instead,
      isClosed: _closed,
      tapped: _tapped,
      notes: [?_imageNote, ?fontNote],
    );
    final text = jsonEncode([facts.instead, _closed, _tapped, facts.notes]);
    if (text == _told) return;
    _told = text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onFacts(facts);
    });
  }

  @override
  Widget build(BuildContext context) {
    _tell();
    if (_instead != null) return const SizedBox.expand();
    final size = widget.isSmall ? _small : _large;
    final isDarkPage = MediaQuery.platformBrightnessOf(context) == .dark;
    // A picture, not a part of the page: it never takes the keyboard from the
    // form, and a screen reader is not interrupted on every change.
    return ExcludeSemantics(
      child: ExcludeFocus(
        child: FittedBox(
          child: DecoratedBox(
            decoration: BoxDecoration(
              // --line-strong of the page.
              color: isDarkPage
                  ? const Color(0xFF8D92A3)
                  : const Color(0xFF74798A),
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
                      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                      platformBrightness: widget.isDark ? .dark : .light,
                    ),
                    child: _phoneApp(),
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
      // Null leaves the page's title alone.
      title: null,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: widget.isDark ? .dark : .light,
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
/// animation, which would replay on every change.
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
