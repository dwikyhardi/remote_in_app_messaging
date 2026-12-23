// How apps get the published messages.
import { useEffect, useRef } from 'react';
import type { ReadToken } from '../api.ts';
import { Button, Icon, IconButton, Switch } from '../controls.tsx';
import { useLoad, useUnsaved, type EnvData } from '../dashboard.ts';
import { attempt, confirm, Dialog, showDialog, showForm } from '../dialogs.tsx';
import { formatTime } from '../format.ts';
import { useShown } from '../list.tsx';
import { CopyBox, ErrorBox, Loading, Page, Section } from '../ui.tsx';
import { RemoteConfigSection } from './remote-config.tsx';
import './delivery.css';

const sample = (address: string, withToken: boolean) => `@override
Future<String> loadMessagesJson() async {
  final response = await http.get(
    Uri.parse('${address}'),${withToken ? "\n    headers: {'Authorization': 'Bearer YOUR_READ_TOKEN'}," : ''}
  );
  if (response.statusCode != 200) {
    throw Exception('Loading messages failed: \${response.statusCode}');
  }
  return response.body;
}`;

export function DeliveryPage({ data }: { data: EnvData }) {
  const { env } = data;
  const requireToken = async (on: boolean) => {
    if (on && !(await confirm({ title: 'Ask for a read token?', text: 'Apps that do not send a token stop getting messages at once. Make a token and put it into your app first.', action: 'Ask for a token' }))) return;
    await attempt(() => data.api.update({ requireToken: on }));
    await data.refresh();
  };
  return (
    <Page title="Delivery">
      <Section title="Read address">
        <p>Apps load the published messages of {env.name} here. Drafts are never part of it.</p>
        <CopyBox text={data.readAddress} label="read address" />
        <Switch checked={env.requireToken} onChange={(e) => void requireToken(e.target.checked)}
          note={env.requireToken ? 'Only apps that send a token from the list below can read the messages.' : 'Anyone who knows the address can read the messages.'}>Ask for a read token</Switch>
      </Section>
      <Section title="In your app">
        <p>Return the messages from loadMessagesJson in your IamHostBindings. This uses the http package:</p>
        <CopyBox text={sample(data.readAddress, env.requireToken)} label="code" />
      </Section>
      <RemoteConfigSection data={data} />
      <Tokens data={data} />
    </Page>
  );
}

function Tokens({ data }: { data: EnvData }) {
  const { data: tokens, error, reload } = useLoad(`${data.key} tokens`, data.api.tokens);
  const { rows, end } = useShown(tokens ?? []);
  // A new token is on screen and was not copied yet.
  const uncopied = useRef(false);
  useUnsaved(() => uncopied.current, 'You did not copy the token. It is shown only this once, so leaving loses it.');
  // The token's dialog must not stay above another page.
  const closeShown = useRef<() => void>(undefined);
  useEffect(() => () => closeShown.current?.(), []);

  const make = async () => {
    let made: ReadToken | undefined;
    await showForm({ title: 'Make a read token', fields: [{ label: 'Name', help: 'Says who uses it, such as Android app.' }], action: 'Make token', onSubmit: async ([name]) => void (made = await data.api.createToken(name!)) });
    if (!made) return;
    const { name, token = '' } = made;
    uncopied.current = true;
    await showDialog((close) => {
      closeShown.current = close;
      const leave = async () => {
        const agreed = !uncopied.current || await confirm({ title: 'Close without copying?', text: 'You did not use the copy button. The token is shown only this once, and there is no way to see it again.', action: 'Close without copying', cancel: 'Go back' });
        if (agreed) close();
      };
      // A wrong click beside it must not lose a token that is shown only once.
      return (
        <Dialog title={`Token ${name}`} sticky onClose={leave} actions={<Button kind="primary" onClick={leave}>Close</Button>}>
          <p>Copy it now. It is shown only this once.</p>
          <CopyBox text={token} label="token" onCopied={() => void (uncopied.current = false)} />
        </Dialog>
      );
    });
    uncopied.current = false;
    closeShown.current = undefined;
    await reload();
  };

  const remove = async (token: ReadToken) => {
    const agreed = await confirm({ title: `Delete the token ${token.name}?`, text: data.env.requireToken ? 'Apps that use it stop getting messages at once.' : 'Apps can no longer use it.', action: 'Delete' });
    if (!agreed) return;
    await attempt(() => data.api.deleteToken(token.id), `The token ${token.name} is deleted.`);
    await reload();
  };

  return (
    <Section title="Read tokens">
      <p>{data.env.requireToken ? 'An app sends one of these to read the messages.' : 'Apps need these only when you turn on "Ask for a read token".'}</p>
      <div className="row"><Button icon="add" onClick={make}>Make a token</Button></div>
      {error ? <ErrorBox error={error} onRetry={reload} /> : !tokens ? <Loading />
        : !tokens.length ? <p>There are no tokens yet.</p>
        : <><ul className="delivery-tokens">
          {rows.map((token) => (
            <li key={token.id}>
              <Icon name="key" />
              <span><b>{token.name}</b><small>Made {formatTime(token.createdAt)}</small></span>
              <IconButton icon="trash" label={`Delete the token ${token.name}`} onClick={() => remove(token)} />
            </li>
          ))}
        </ul>{end}</>}
    </Section>
  );
}
