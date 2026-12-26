import { ApiError, api, type Session } from '../api.ts';
import { loggedIn } from '../dashboard.ts';
import { FieldsForm, type FormField } from '../dialogs.tsx';
import { Notice } from '../ui.tsx';

export const newPassword: FormField[] = [
  { label: 'New password', help: '12 characters or more.', autoComplete: 'new-password', isPassword: true, check: (value) => (value.length < 12 || value.length > 256 ? 'Use 12 to 256 characters.' : undefined) },
  { label: 'New password again', autoComplete: 'new-password', isPassword: true, check: (value, all) => (value === all.at(-2) ? undefined : 'The two passwords differ.') },
];

/** `again` means that the login ended while the user was working. */
export const LoginPage = ({ again }: { again: boolean }) => (
  <main className="lonely">
    <p>In-app messages</p>
    <h1>Log in</h1>
    {again && <Notice>You were logged out. Log in again to go on where you were.</Notice>}
    <FieldsForm fields={[{ label: 'User name', autoComplete: 'username' }, { label: 'Password', autoComplete: 'current-password', isPassword: true }]} action="Log in" onSubmit={async ([username, password]) => loggedIn(await api.login(username!, password!))} />
  </main>
);

export const SetupPage = () => (
  <main className="lonely">
    <p>In-app messages</p>
    <h1>Welcome</h1>
    <FieldsForm
      intro="Create the account you will log in with. The setup code is in the server's log, printed when it started."
      fields={[{ label: 'Setup code' }, { label: 'User name', autoComplete: 'username' }, ...newPassword]}
      action="Create account"
      onSubmit={async ([token, username, password]) => {
        let session: Session;
        try {
          session = await api.setup(token!, username!, password!);
        } catch (error) {
          if (!(error instanceof ApiError) || error.code !== 'setup_done') throw error;
          // Somebody else finished the setup; the login screen is next.
          session = await api.session();
        }
        loggedIn(session);
      }}
    />
  </main>
);
