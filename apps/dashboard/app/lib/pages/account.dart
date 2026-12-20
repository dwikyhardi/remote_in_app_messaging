import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../dashboard.dart';
import '../widgets.dart';

/// Shown until the server said who is logged in.
class StartPage extends StatelessWidget {
  const StartPage({required this.error, required this.onRetry, super.key});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: error == null
        ? const LoadingBox()
        : ErrorBox(error: error!, onRetry: onRetry),
  );
}

class LoginPage extends StatelessWidget {
  const LoginPage({required this.dashboard, required this.again, super.key});

  final Dashboard dashboard;

  /// The login ended while the user was working.
  final bool again;

  @override
  Widget build(BuildContext context) => _FormPage(
    title: 'Log in',
    notice: again
        ? 'You were logged out. Log in again to go on where you were.'
        : null,
    form: FieldsForm(
      fields: const [
        Field('User name', autofill: AutofillHints.username),
        Field(
          'Password',
          autofill: AutofillHints.password,
          isPassword: true,
        ),
      ],
      action: 'Log in',
      onSubmit: (values) async {
        final session = await dashboard.api.login(values[0], values[1]);
        dashboard.loggedIn(session);
      },
    ),
  );
}

class SetupPage extends StatelessWidget {
  const SetupPage({required this.dashboard, super.key});

  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) => _FormPage(
    title: 'Welcome',
    form: FieldsForm(
      intro:
          'Create the account you will log in with. The setup code is in the '
          "server's log, printed when it started.",
      fields: const [
        Field('Setup code'),
        Field('User name', autofill: AutofillHints.username),
        ..._newPassword,
      ],
      action: 'Create account',
      onSubmit: (values) async {
        final Session session;
        try {
          session = await dashboard.api.setup(values[0], values[1], values[2]);
        } on ApiException catch (error) {
          if (error.code != 'setup_done') rethrow;
          // Somebody else finished the setup; the login screen is next.
          return dashboard.loggedIn(await dashboard.api.session());
        }
        dashboard.loggedIn(session);
      },
    ),
  );
}

const _newPassword = [
  Field(
    'New password',
    help: '12 characters or more.',
    autofill: AutofillHints.newPassword,
    isPassword: true,
    check: checkNewPassword,
  ),
  Field(
    'New password again',
    autofill: AutofillHints.newPassword,
    isPassword: true,
    check: _sameAsBefore,
  ),
];

String? _sameAsBefore(String value, List<String> all) =>
    value == all[all.length - 2] ? null : 'The two passwords differ.';

Future<void> changePassword(BuildContext context, Dashboard dashboard) async {
  final messenger = ScaffoldMessenger.of(context);
  final done = await showForm(
    context,
    title: 'Change password',
    intro: 'This logs you out everywhere else.',
    fields: const [
      Field(
        'Current password',
        autofill: AutofillHints.password,
        isPassword: true,
      ),
      ..._newPassword,
    ],
    action: 'Change password',
    onSubmit: (values) => dashboard.api.changePassword(values[0], values[1]),
  );
  if (done) notify(messenger, 'Your password is changed.');
}

/// The account menu in the app bar.
class AccountMenu extends StatelessWidget {
  const AccountMenu({required this.dashboard, super.key});

  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    icon: const Icon(Icons.account_circle_outlined),
    tooltip: 'Account',
    onSelected: (choose) => choose(),
    itemBuilder: (_) => [
      PopupMenuItem(
        enabled: false,
        child: Text(
          'Logged in as ${dashboard.session?.username}\n'
          'Dashboard ${dashboard.session?.version}',
        ),
      ),
      PopupMenuItem(
        value: () => changePassword(context, dashboard),
        child: const Text('Change password'),
      ),
      PopupMenuItem(value: dashboard.logOut, child: const Text('Log out')),
    ],
  );
}

class _FormPage extends StatelessWidget {
  const _FormPage({required this.title, required this.form, this.notice});

  final String title;
  final String? notice;
  final Widget form;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text(
                  'In-app messages',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                if (notice != null) NoticeBox(notice!),
                form,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
