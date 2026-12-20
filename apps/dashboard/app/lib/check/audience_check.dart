import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:remote_in_app_messaging/remote_in_app_messaging.dart';

import '../editor/inputs.dart';
import '../format.dart';
import '../messages.dart';
import '../widgets.dart';
import 'audience.dart';

/// "Who will see this?": runs the package's own engine over raw [messages].
class AudienceCheck extends StatefulWidget {
  const AudienceCheck({
    required this.messages,
    this.env = 'production',
    super.key,
  });

  final List<Map<String, dynamic>> messages;

  /// What the app of this person most likely reports as its environment.
  final String env;

  @override
  State<AudienceCheck> createState() => _AudienceCheckState();
}

class _AudienceCheckState extends State<AudienceCheck> {
  late KnownValues _known = KnownValues(widget.messages);

  IamTriggerType _trigger = .onLaunch;
  final _route = TextEditingController();
  final _event = TextEditingController();
  final _params = <_Param>[];

  final _userId = TextEditingController(text: 'user-1');
  final _platform = TextEditingController(text: 'android');
  late final _env = TextEditingController(text: widget.env);
  final _version = TextEditingController(text: '1.0.0');
  final _organization = TextEditingController();
  List<String> _roles = const [];
  final _attributes = <String, List<String>>{};
  final _when = TextEditingController();

  /// What earlier messages did to this person, by message id.
  final _history = <String, IamMessageState>{};

  AudienceAnswer? _answer;
  int _question = 0;

  List<TextEditingController> get _texts => [
    _route,
    _event,
    _userId,
    _platform,
    _env,
    _version,
    _organization,
    _when,
  ];

  @override
  void initState() {
    super.initState();
    for (final text in _texts) {
      text.addListener(_ask);
    }
    _ask();
  }

  @override
  void didUpdateWidget(AudienceCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    _known = KnownValues(widget.messages);
    _ask();
  }

  @override
  void dispose() {
    for (final text in _texts) {
      text.dispose();
    }
    for (final param in _params) {
      param.dispose();
    }
    super.dispose();
  }

  DateTime? get _moment => _when.text.trim().isEmpty
      ? DateTime.now()
      : DateTime.tryParse(_when.text.trim());

  void _ask() => unawaited(_work());

  Future<void> _work() async {
    final question = ++_question;
    final now = _moment;
    AudienceAnswer? answer;
    final isUsable =
        _trigger != .onEvent || _params.every((param) => param.isValid);
    if (now != null && isUsable) {
      final organization = _organization.text.trim();
      answer = await checkAudience(
        messages: widget.messages,
        happened: switch (_trigger) {
          .onLaunch => const IamTriggerContext.launch(),
          .onRoute => IamTriggerContext.route(_route.text.trim()),
          .onEvent => IamTriggerContext.event(
            _event.text.trim(),
            params: {
              for (final param in _params)
                if (param.name.text.trim().isNotEmpty)
                  param.name.text.trim(): param.value,
            },
          ),
        },
        person: IamUserContext(
          userId: _userId.text.trim(),
          platform: _platform.text.trim(),
          env: _env.text.trim(),
          appVersion: _version.text.trim(),
          organizationId: organization.isEmpty ? null : organization,
          roles: _roles,
          attributes: _attributes,
        ),
        now: now,
        history: _history,
      );
    }
    // A later change may already have asked again.
    if (mounted && question == _question) setState(() => _answer = answer);
  }

  Future<void> _pickMoment() async {
    final start = _moment?.toLocal() ?? DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: start,
      firstDate: DateTime(start.year - 20),
      lastDate: DateTime(start.year + 20),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
    );
    if (time == null || !mounted) return;
    final picked = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    _when.text = picked.toString().substring(0, 16);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = EdgeInsets.all(16);
      final form = [_whatHappened(), _person(), _pastMessages()];
      final answer = _answer;
      final headline = _Headline(answer);
      final details = answer == null ? null : _Details(answer);
      if (constraints.maxWidth < 840) {
        return SingleChildScrollView(
          padding: gap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [headline, ...form, ?details],
          ),
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 400,
            child: SingleChildScrollView(
              primary: false,
              padding: gap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: form,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              padding: gap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [headline, ?details],
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _whatHappened() => Section(
    title: 'What happens',
    children: [
      RadioGroup<IamTriggerType>(
        groupValue: _trigger,
        onChanged: (value) {
          setState(() => _trigger = value!);
          _ask();
        },
        child: Column(
          children: [
            for (final (type, name) in const [
              (IamTriggerType.onLaunch, 'on_launch'),
              (IamTriggerType.onRoute, 'on_route'),
              (IamTriggerType.onEvent, 'on_event'),
            ])
              RadioListTile(
                value: type,
                title: Text(triggerNames[name]!),
                contentPadding: EdgeInsets.zero,
              ),
          ],
        ),
      ),
      if (_trigger == .onRoute)
        _SuggestField(
          key: const ValueKey('route'),
          label: 'Screen path',
          help: 'Exactly as the app reports it, such as /home.',
          controller: _route,
          options: _known.routes,
        ),
      if (_trigger == .onEvent) ...[
        _SuggestField(
          key: const ValueKey('event'),
          label: 'Event name',
          controller: _event,
          options: _known.events,
        ),
        for (final param in _params)
          _ParamFields(
            key: ObjectKey(param),
            param: param,
            known: _known,
            onChanged: () {
              setState(() {});
              _ask();
            },
            onRemove: () {
              setState(() => _params.remove(param));
              _ask();
              // Its fields are still on screen until the next frame.
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => param.dispose(),
              );
            },
          ),
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Add event detail'),
          onPressed: () {
            final param = _Param();
            param.name.addListener(_ask);
            param.text.addListener(_ask);
            setState(() => _params.add(param));
          },
        ),
      ],
      TextField(
        controller: _when,
        decoration: InputDecoration(
          labelText: 'Date and time',
          hintText: '2026-01-31 14:30',
          helperText:
              'Empty means now. Uses the time zone of this browser '
              '(${formatOffset((_moment ?? DateTime.now()).timeZoneOffset)}).',
          helperMaxLines: 3,
          errorText: _moment == null ? 'Write it like 2026-01-31 14:30.' : null,
          suffixIcon: IconButton(
            icon: const Icon(Icons.calendar_month),
            tooltip: 'Choose a date and time',
            onPressed: _pickMoment,
          ),
        ),
      ),
    ],
  );

  Widget _person() => Section(
    title: 'This person',
    children: [
      _SuggestField(
        label: 'User id',
        controller: _userId,
        options: _known.userIds,
      ),
      _SuggestField(
        label: 'Phone system',
        controller: _platform,
        options: _known.platforms,
      ),
      _SuggestField(
        label: 'Environment',
        help: 'The name the app reports, such as production.',
        controller: _env,
        options: _known.envs,
      ),
      TextField(
        controller: _version,
        decoration: const InputDecoration(labelText: 'App version'),
      ),
      _SuggestField(
        label: 'Organization',
        help: 'Empty means none.',
        controller: _organization,
        options: _known.organizations,
      ),
      ListInput(
        label: 'Roles',
        hint: 'None',
        value: _roles,
        suggestions: [..._known.roles],
        onChanged: (roles) {
          _roles = [...?roles?.cast<String>()];
          _ask();
        },
      ),
      if (_known.attributes.isNotEmpty)
        const Text('What your own rules ask for:'),
      for (final MapEntry(key: name, value: values)
          in _known.attributes.entries)
        ListInput(
          key: ValueKey('attribute $name'),
          label: name,
          hint: 'Your app reports nothing',
          value: _attributes[name] ?? const [],
          suggestions: [...values],
          onChanged: (reported) {
            _attributes[name] = [...?reported?.cast<String>()];
            _ask();
          },
        ),
    ],
  );

  Widget _pastMessages() {
    final ids = {for (final raw in widget.messages) ?readMessage(raw)?.id};
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: const Text("This person's history"),
        subtitle: const Text('A new phone, unless you change it'),
        childrenPadding: const EdgeInsets.all(16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final id in ids)
            _PastMessage(
              key: ValueKey(id),
              id: id,
              state: _history[id] ?? const IamMessageState(),
              onChanged: (state) {
                setState(() => _history[id] = state);
                _ask();
              },
            ),
        ],
      ),
    );
  }
}

/// A text field that offers the values used in the messages.
class _SuggestField extends StatefulWidget {
  const _SuggestField({
    required this.label,
    required this.controller,
    required this.options,
    this.help,
    super.key,
  });

  final String label;
  final String? help;
  final TextEditingController controller;
  final Set<String> options;

  @override
  State<_SuggestField> createState() => _SuggestFieldState();
}

class _SuggestFieldState extends State<_SuggestField> {
  final _focus = FocusNode();
  late final String _atFirst = widget.controller.text;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Autocomplete<String>(
    textEditingController: widget.controller,
    focusNode: _focus,
    optionsBuilder: (value) {
      final typed = value.text.trim();
      final finished = widget.options.contains(typed);
      // Typed to the end: a list that stays open would cover what is below.
      if (finished && typed != _atFirst) return const [];
      // A value filled in from the start offers the others, to switch quickly.
      final others = widget.options.where(
        (option) =>
            option != typed &&
            (finished || option.toLowerCase().contains(typed.toLowerCase())),
      );
      // Enter takes the first option, which must not replace what was typed.
      return [if (typed.isNotEmpty && others.isNotEmpty) typed, ...others];
    },
    fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
        TextField(
          controller: controller,
          focusNode: focusNode,
          onSubmitted: (_) => onSubmitted(),
          decoration: InputDecoration(
            labelText: widget.label,
            helperText: widget.help,
            helperMaxLines: 2,
          ),
        ),
  );
}

enum _ParamType {
  text('Text'),
  number('Number'),
  flag('True or false'),
  empty('Empty');

  _ParamType(this.label);

  final String label;
}

/// One detail of the event.
class _Param {
  final name = TextEditingController();
  final text = TextEditingController();
  _ParamType type = .text;
  bool flag = true;

  bool get isValid => type != .number || num.tryParse(text.text.trim()) != null;

  Object? get value => switch (type) {
    .text => text.text,
    .number => num.parse(text.text.trim()),
    .flag => flag,
    .empty => null,
  };

  void dispose() {
    name.dispose();
    text.dispose();
  }
}

class _ParamFields extends StatelessWidget {
  const _ParamFields({
    required this.param,
    required this.known,
    required this.onChanged,
    required this.onRemove,
    super.key,
  });

  final _Param param;
  final KnownValues known;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Expanded(
        child: Column(
          spacing: 8,
          children: [
            _SuggestField(
              label: 'Detail name',
              controller: param.name,
              options: known.params,
            ),
            DropdownButtonFormField<_ParamType>(
              initialValue: param.type,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Kind of value'),
              items: [
                for (final type in _ParamType.values)
                  DropdownMenuItem(value: type, child: Text(type.label)),
              ],
              onChanged: (type) {
                param.type = type!;
                onChanged();
              },
            ),
            switch (param.type) {
              .text => _SuggestField(
                label: 'Value',
                controller: param.text,
                options: known.paramTexts,
              ),
              .number => ListenableBuilder(
                listenable: param.text,
                builder: (context, _) => TextField(
                  controller: param.text,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Value',
                    errorText: param.isValid
                        ? null
                        : 'Write a number, such as 5 or 2.5.',
                  ),
                ),
              ),
              .flag => SwitchListTile(
                value: param.flag,
                title: Text(param.flag ? 'Value: true' : 'Value: false'),
                contentPadding: EdgeInsets.zero,
                onChanged: (flag) {
                  param.flag = flag;
                  onChanged();
                },
              ),
              .empty => const SizedBox.shrink(),
            },
          ],
        ),
      ),
      IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: 'Remove this event detail',
        onPressed: onRemove,
      ),
    ],
  );
}

class _PastMessage extends StatelessWidget {
  const _PastMessage({
    required this.id,
    required this.state,
    required this.onChanged,
    super.key,
  });

  final String id;
  final IamMessageState state;
  final ValueChanged<IamMessageState> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(id, style: Theme.of(context).textTheme.titleSmall),
        TextFormField(
          initialValue: '${state.impressions}',
          keyboardType: TextInputType.number,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          decoration: InputDecoration(labelText: 'Times $id was shown'),
          validator: (text) =>
              _times(text) == null ? 'Write 0 or a whole number.' : null,
          onChanged: (text) => onChanged(
            state.copyWith(impressions: _times(text) ?? 0),
          ),
        ),
        CheckboxListTile(
          value: state.dismissed,
          title: Text(
            'Closed without tapping a button',
            semanticsLabel: '$id was closed without tapping a button',
          ),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: (closed) => onChanged(state.copyWith(dismissed: closed!)),
        ),
      ],
    ),
  );

  static int? _times(String? text) {
    final times = int.tryParse((text ?? '').trim());
    return times == null || times < 0 ? null : times;
  }
}

/// The one thing people come for, read out again whenever it changes.
class _Headline extends StatelessWidget {
  const _Headline(this.answer);

  /// Null while an input cannot be used.
  final AudienceAnswer? answer;

  @override
  Widget build(BuildContext context) {
    final answer = this.answer;
    final shown = answer?.shown;
    final variant = answer?.variant;
    final isSeen = shown != null;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final color = isSeen ? colors.onPrimaryContainer : colors.onSurfaceVariant;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Card(
        color: isSeen
            ? colors.primaryContainer
            : colors.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            spacing: 12,
            children: [
              Icon(
                isSeen ? Icons.visibility : Icons.visibility_off,
                color: color,
              ),
              Expanded(
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: color),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        _title(shown),
                        style: text.titleMedium?.copyWith(color: color),
                      ),
                      if (variant != null) Text(_describe(variant)),
                      if (variant != null && variant.delay > Duration.zero)
                        Text(
                          'It appears after '
                          '${variant.delay.inMilliseconds / 1000} seconds.',
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _title(MessageAnswer? shown) {
    if (answer == null) return 'Correct the marked field first.';
    if (shown == null) return 'This person sees no message.';
    return 'This person sees "${shown.name}".';
  }

  String _describe(VariantAnswer variant) {
    final index = variant.index;
    if (index == null) {
      return 'It has ${variant.total} variants. The phone keeps the variant '
          'this person saw first.';
    }
    final title = variant.title.isEmpty ? '' : ': "${variant.title}"';
    return variant.total == 1
        ? 'It has one variant$title.'
        : 'Variant ${index + 1} of ${variant.total}$title.';
  }
}

class _Details extends StatelessWidget {
  const _Details(this.answer);

  final AudienceAnswer answer;

  @override
  Widget build(BuildContext context) {
    final others = answer.messages.where((message) => !message.shows);
    final later = [...others.where((message) => message.fits)];
    final hidden = [...others.where((message) => !message.fits)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        if (later.isNotEmpty)
          Section(
            title: 'Would fit too, but come later in the list',
            children: [
              const Text('Only the first message that fits gets its turn.'),
              for (final message in later) _Entry(message, Icons.schedule),
            ],
          ),
        if (hidden.isNotEmpty)
          Section(
            title: 'Do not show, and why',
            children: [
              for (final message in hidden) _Entry(message, Icons.block),
            ],
          ),
      ],
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.message, this.icon);

  final MessageAnswer message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(icon, size: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(message.name, style: text.titleSmall),
                if (message.title.isNotEmpty)
                  Text(message.title, style: text.bodySmall),
                for (final reason in message.reasons) Text(reason),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
