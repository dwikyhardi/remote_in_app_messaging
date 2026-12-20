import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'editor/leave_guard_stub.dart'
    if (dart.library.js_interop) 'editor/leave_guard_web.dart';

/// Loads something, then shows it. Keeps showing the old data while [load]
/// runs again.
class LoadView<T> extends StatefulWidget {
  const LoadView({required this.load, required this.builder, super.key});

  final Future<T> Function() load;
  final Widget Function(
    BuildContext context,
    T data,
    Future<void> Function() reload,
  )
  builder;

  @override
  State<LoadView<T>> createState() => _LoadViewState<T>();
}

class _LoadViewState<T> extends State<LoadView<T>> {
  T? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    T? data;
    Object? failure;
    try {
      data = await widget.load();
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    setState(() {
      if (failure == null) _data = data;
      _error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_error case final error?) {
      return ErrorBox(
        error: error,
        onRetry: () {
          setState(() => _error = null);
          unawaited(_load());
        },
      );
    }
    final data = _data;
    return data == null
        ? const LoadingBox()
        : widget.builder(context, data, _load);
  }
}

class LoadingBox extends StatelessWidget {
  const LoadingBox({super.key});

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: CircularProgressIndicator(semanticsLabel: 'Loading'),
    ),
  );
}

class ErrorBox extends StatelessWidget {
  const ErrorBox({required this.error, this.onRetry, super.key});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Semantics(
            liveRegion: true,
            child: Text('$error', textAlign: TextAlign.center),
          ),
          if (onRetry != null)
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

/// A highlighted line of text: a notice, a warning or an error.
class NoticeBox extends StatelessWidget {
  const NoticeBox(
    this.text, {
    this.isError = false,
    this.action,
    super.key,
  });

  final String text;
  final bool isError;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = isError
        ? colors.onErrorContainer
        : colors.onSecondaryContainer;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isError ? colors.errorContainer : colors.secondaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            spacing: 12,
            children: [
              Icon(
                isError ? Icons.error_outline : Icons.info_outline,
                color: foreground,
              ),
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Text(text, style: TextStyle(color: foreground)),
                    ?action,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A page with nothing to show, and where to go instead.
class EmptyPage extends StatelessWidget {
  const EmptyPage(
    this.text, {
    required this.action,
    required this.onAction,
    super.key,
  });

  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: NoticeBox(
      text,
      action: TextButton(onPressed: onAction, child: Text(action)),
    ),
  );
}

/// A scrolling page with a heading.
class PageBody extends StatelessWidget {
  const PageBody({
    required this.title,
    required this.children,
    this.actions = const [],
    super.key,
  });

  final String title;
  final List<Widget> actions;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            PageHeader(title: title, actions: actions),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class PageHeader extends StatelessWidget {
  const PageHeader({required this.title, this.actions = const [], super.key});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 16,
    runSpacing: 8,
    children: [
      Semantics(
        header: true,
        child: Text(title, style: Theme.of(context).textTheme.headlineSmall),
      ),
      if (actions.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: actions),
    ],
  );
}

/// A card with a heading and things below each other.
class Section extends StatelessWidget {
  const Section({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          ...children,
        ],
      ),
    ),
  );
}

/// Text people want to take somewhere else.
class CopyBox extends StatelessWidget {
  const CopyBox(this.text, {required this.label, this.onCopied, super.key});

  final String text;

  /// What is copied, such as `read address`.
  final String label;
  final VoidCallback? onCopied;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              text,
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.copy),
          tooltip: 'Copy the $label',
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              await Clipboard.setData(ClipboardData(text: text));
              notify(messenger, 'Copied the $label.');
              onCopied?.call();
            } on Object {
              // Browsers refuse on pages without HTTPS.
              notify(
                messenger,
                'This browser did not allow copying. '
                'Select the text and copy it by hand.',
                isError: true,
              );
            }
          },
        ),
      ],
    ),
  );
}

/// Makes the dashboard and the browser ask before the page goes away while
/// [isUnsaved]. `Dashboard` has the words for it.
class LeaveGuard extends StatefulWidget {
  const LeaveGuard({required this.isUnsaved, required this.child, super.key});

  final bool isUnsaved;
  final Widget child;

  @override
  State<LeaveGuard> createState() => _LeaveGuardState();
}

class _LeaveGuardState extends State<LeaveGuard> {
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    _stop = guardPage(() => widget.isUnsaved);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !widget.isUnsaved, child: widget.child);
}

/// A short notice at the bottom. Errors stay until they are closed.
void notify(
  ScaffoldMessengerState messenger,
  String text, {
  bool isError = false,
}) {
  if (!messenger.mounted) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(content: Text(text), showCloseIcon: true, persist: isError),
    );
}

/// Runs [action]. Shows [done] when it worked, or else what went wrong.
Future<bool> attempt(
  BuildContext context,
  Future<void> Function() action, {
  String? done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on Object catch (error) {
    // The login screen that is open now already says it.
    if (error is! ApiException || error.code != 'login_required') {
      notify(messenger, '$error', isError: true);
    }
    return false;
  }
  if (done != null) notify(messenger, done);
  return true;
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  String cancel = 'Cancel',
}) async {
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(text),
      scrollable: true,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return agreed ?? false;
}

/// One input of a [FieldsForm].
class Field {
  const Field(
    this.label, {
    this.initial = '',
    this.help,
    this.autofill,
    this.isPassword = false,
    this.isSlug = false,
    this.check,
  });

  /// Asks for [name] to be typed before something is deleted.
  factory Field.typeToConfirm(String name) => Field(
    'Type $name to confirm',
    check: (value, _) => value == name ? null : 'Type exactly: $name',
  );

  final String label;
  final String initial;
  final String? help;

  /// One of [AutofillHints], so that password managers work.
  final String? autofill;
  final bool isPassword;

  /// The short name used in addresses. Follows the first field until the user
  /// types one.
  final bool isSlug;

  /// Returns what is wrong, or null. Gets all values of the form too.
  final String? Function(String value, List<String> all)? check;
}

String? checkNewPassword(String value, List<String> _) =>
    value.length < 12 || value.length > 256
    ? 'Use 12 to 256 characters.'
    : null;

final RegExp _slugPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,62}$');

/// `My Shop!` as `my-shop`.
String slugOf(String name) {
  final slug = name
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.length <= 63 ? slug : slug.substring(0, 63);
}

/// Text fields with a submit button. Shows an error thrown by [onSubmit] and
/// keeps what was typed.
class FieldsForm extends StatefulWidget {
  const FieldsForm({
    required this.fields,
    required this.action,
    required this.onSubmit,
    this.intro,
    this.onCancel,
    super.key,
  });

  final String? intro;
  final List<Field> fields;
  final String action;
  final Future<void> Function(List<String> values) onSubmit;
  final VoidCallback? onCancel;

  @override
  State<FieldsForm> createState() => _FieldsFormState();
}

class _FieldsFormState extends State<FieldsForm> {
  final _form = GlobalKey<FormState>();
  late final List<TextEditingController> _inputs = [
    for (final field in widget.fields)
      TextEditingController(text: field.initial),
  ];
  bool _slugTyped = false;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    for (final input in _inputs) {
      input.dispose();
    }
    super.dispose();
  }

  // Passwords count as typed, spaces included.
  List<String> get _values => [
    for (final (i, field) in widget.fields.indexed)
      field.isPassword ? _inputs[i].text : _inputs[i].text.trim(),
  ];

  String? _problem(int i) {
    final field = widget.fields[i];
    final value = _values[i];
    if (value.isEmpty) return 'Fill this in.';
    if (field.isSlug && !_slugPattern.hasMatch(value)) {
      return 'Use small letters, numbers and dashes, 63 at most.';
    }
    return field.check?.call(value, _values);
  }

  void _changed(int i) {
    if (widget.fields[i].isSlug) _slugTyped = true;
    if (i != 0 || _slugTyped) return;
    for (final (other, field) in widget.fields.indexed) {
      if (field.isSlug) _inputs[other].text = slugOf(_inputs[0].text);
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    Object? failure;
    try {
      await widget.onSubmit(_values);
      TextInput.finishAutofillContext();
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final fields = widget.fields;
    return Form(
      key: _form,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (widget.intro case final intro?) Text(intro),
            for (final (i, field) in fields.indexed)
              TextFormField(
                controller: _inputs[i],
                autofocus: i == 0,
                obscureText: field.isPassword,
                autocorrect: false,
                enableSuggestions: !field.isPassword,
                autofillHints: field.autofill == null
                    ? null
                    : [field.autofill!],
                textInputAction: i == fields.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
                decoration: InputDecoration(
                  labelText: field.label,
                  helperText: field.help,
                  helperMaxLines: 4,
                  errorMaxLines: 4,
                ),
                validator: (_) => _problem(i),
                onChanged: (_) => _changed(i),
                onFieldSubmitted: i == fields.length - 1
                    ? (_) => _submit()
                    : null,
              ),
            if (_error case final error?) NoticeBox('$error', isError: true),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.onCancel != null)
                  TextButton(
                    onPressed: widget.onCancel,
                    child: const Text('Cancel'),
                  ),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? 'One moment...' : widget.action),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows a [FieldsForm] in a dialog. True when [onSubmit] worked.
Future<bool> showForm(
  BuildContext context, {
  required String title,
  required List<Field> fields,
  required String action,
  required Future<void> Function(List<String> values) onSubmit,
  String? intro,
}) async {
  final done = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: FieldsForm(
          intro: intro,
          fields: fields,
          action: action,
          onCancel: () => Navigator.pop(context, false),
          onSubmit: (values) async {
            await onSubmit(values);
            if (context.mounted) Navigator.pop(context, true);
          },
        ),
      ),
    ),
  );
  return done ?? false;
}
