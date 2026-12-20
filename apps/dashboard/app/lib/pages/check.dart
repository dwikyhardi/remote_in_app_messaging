import 'package:material_ui/material_ui.dart';

import '../check/audience_check.dart';
import '../messages.dart';
import '../shell.dart';
import '../widgets.dart';

/// "Who will see this?", for the drafts or for what apps read now.
class CheckPage extends StatefulWidget {
  const CheckPage({required this.data, super.key});

  final EnvData data;

  @override
  State<CheckPage> createState() => _CheckPageState();
}

class _CheckPageState extends State<CheckPage> {
  bool _published = false;

  @override
  Widget build(BuildContext context) {
    final draft = widget.data.draft;
    final messages = _published
        ? messagesOf(draft.published?.document)
        : [for (final message in draft.messages) message.json];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: PageHeader(
            title: 'Who sees it',
            actions: [
              SegmentedButton(
                segments: [
                  const ButtonSegment(value: false, label: Text('Drafts')),
                  ButtonSegment(
                    value: true,
                    label: const Text('Published'),
                    enabled: draft.published != null,
                  ),
                ],
                selected: {_published},
                onSelectionChanged: (choice) =>
                    setState(() => _published = choice.single),
              ),
            ],
          ),
        ),
        Expanded(
          child: messages.isEmpty
              ? EmptyPage(
                  'There are no messages to check yet.',
                  action: 'Go to messages',
                  onAction: () => widget.data.go('messages'),
                )
              : AudienceCheck(
                  messages: messages,
                  env: widget.data.env.slug,
                ),
        ),
      ],
    );
  }
}
