import 'package:material_ui/material_ui.dart';

import '../address.dart';
import '../api.dart';
import '../dashboard.dart';
import '../format.dart';
import '../widgets.dart';
import 'account.dart';

/// The apps and environments to choose from.
class AppsPage extends StatelessWidget {
  const AppsPage({required this.dashboard, super.key});

  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('In-app messages'),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Load again',
          onPressed: dashboard.reload,
        ),
        AccountMenu(dashboard: dashboard),
      ],
    ),
    body: LoadView(
      load: () async => dashboard.apps = await dashboard.api.apps(),
      builder: (context, apps, _) => PageBody(
        title: 'Your apps',
        actions: [
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add an app'),
            onPressed: () => _addApp(context),
          ),
        ],
        children: [
          if (apps.isEmpty)
            const NoticeBox(
              'Add your first app to start. You can then write messages for '
              'it, look at them on a phone, and publish them.',
            ),
          for (final app in apps)
            Section(
              title: app.name,
              children: [
                for (final env in app.envs)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.phone_iphone),
                    title: Text(env.name),
                    subtitle: Text(
                      '${count(env.messageCount, 'message')} in drafts. '
                      '${env.publishedNumber == null ? 'Nothing is '
                                'published yet.' : 'Version '
                                '${env.publishedNumber} is live.'}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => dashboard.go(
                      Address(app.slug, env.slug, 'messages'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    ),
  );

  Future<void> _addApp(BuildContext context) => showForm(
    context,
    title: 'Add an app',
    fields: [
      const Field('App name'),
      const Field('Short name', help: _slugHelp, isSlug: true),
      Field(
        'Environments',
        initial: 'Production',
        help:
            'One or more, with commas between them, such as '
            'Staging, Production. You can add more later.',
        check: (value, _) => _checkEnvs(value),
      ),
    ],
    action: 'Add',
    onSubmit: (values) async {
      final envs = _envs(values[2]);
      await dashboard.api.createApp(values[1], values[0], envs);
      dashboard.open(Address(values[1], envs.keys.first, 'messages'));
    },
  );

  static Iterable<String> _envNames(String text) =>
      text.split(',').map((name) => name.trim()).where((n) => n.isNotEmpty);

  static Map<String, String> _envs(String text) => {
    for (final name in _envNames(text)) slugOf(name): name,
  };

  static String? _checkEnvs(String text) {
    final names = <String, String>{};
    for (final name in _envNames(text)) {
      final slug = slugOf(name);
      if (names[slug] case final other? when slug.isNotEmpty) {
        return '"$other" and "$name" both get the short name $slug. Change '
            'one of them.';
      }
      names[slug] = name;
    }
    return names.isEmpty || names.containsKey('')
        ? 'Every environment needs a letter or a number in its name.'
        : null;
  }
}

const _slugHelp =
    'Part of the address your app reads. It cannot be changed later.';

Future<void> addEnvironment(
  BuildContext context,
  Dashboard dashboard,
  AppInfo app,
) async {
  String? slug;
  final done = await showForm(
    context,
    title: 'Add an environment to ${app.name}',
    fields: const [
      Field('Environment name', help: 'Such as Staging.'),
      Field('Short name', help: _slugHelp, isSlug: true),
    ],
    action: 'Add',
    onSubmit: (values) async {
      await dashboard.api.createEnv(app.slug, values[1], values[0]);
      slug = values[1];
    },
  );
  // Only now, so that a question about unsaved text is not below the form.
  if (done) dashboard.go(Address(app.slug, slug!, 'messages'));
}
