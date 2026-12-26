// The frame around every page of one environment.
import { useState, type ComponentType } from 'react';
import { home, PAGES, type Address, type PageName } from './address.ts';
import { ApiError, api } from './api.ts';
import { Icon, IconButton, Menu, type IconName } from './controls.tsx';
import { go, logOut, reload, useDashboard, useEnv, type EnvData } from './dashboard.ts';
import { Dialog, notify, showForm } from './dialogs.tsx';
import { factsOf } from './messages.ts';
import { newPassword } from './pages/account.tsx';
import { PreviewHost } from './preview/host.tsx';
import { CheckPage } from './pages/check.tsx';
import { DeliveryPage } from './pages/delivery.tsx';
import { EditMessagePage, NewMessagePage } from './pages/edit-message.tsx';
import { HistoryPage, VersionPage } from './pages/history.tsx';
import { MessagesPage } from './pages/messages.tsx';
import { PublishPage } from './pages/publish.tsx';
import { SettingsPage } from './pages/settings.tsx';
import { EmptyPage, ErrorBox, Link, Loading } from './ui.tsx';

const NAMES: Record<PageName, [string, IconName]> = {
  messages: ['Messages', 'messages'], check: ['Who sees it', 'person'], publish: ['Publish', 'publish'], history: ['History', 'history'], delivery: ['Delivery', 'cloud'], settings: ['Settings', 'settings'],
};
const VIEWS: Record<PageName | 'new', ComponentType<{ data: EnvData }>> = {
  messages: MessagesPage, new: NewMessagePage, check: CheckPage, publish: PublishPage, history: HistoryPage, delivery: DeliveryPage, settings: SettingsPage,
};
const viewOf = ({ page, item }: Address) => (item !== undefined && page === 'messages' ? EditMessagePage : item !== undefined && page === 'history' ? VersionPage : VIEWS[page || 'messages']);

async function changePassword() {
  const done = await showForm({
    title: 'Change password',
    intro: 'This logs you out everywhere else.',
    fields: [{ label: 'Current password', autoComplete: 'current-password', isPassword: true }, ...newPassword],
    action: 'Change password',
    onSubmit: ([current, next]) => api.changePassword(current!, next!),
  });
  if (done) notify('Your password is changed.');
}
/** The buttons at the right of the bar, on every page. */
export function BarActions() {
  const { session } = useDashboard();
  return (
    <>
      <IconButton icon="refresh" label="Load again" onClick={reload} />
      <Menu label="Account" icon="account" note={<>Logged in as {session?.user?.username}<br />Dashboard {session?.version}</>} items={[{ label: 'Change password', onChoose: changePassword }, { label: 'Log out', onChoose: logOut }]} />
    </>
  );
}

export function Shell({ address, visit }: { address: Address; visit: number }) {
  const { apps } = useDashboard();
  const { data, error, retry } = useEnv(address, visit);
  const [isOpen, setIsOpen] = useState(false);
  const open: PageName = address.page === 'new' ? 'messages' : (address.page as PageName);
  const changes = data ? factsOf(data.draft).changes : 0;
  const links = (
    <nav aria-label="Pages" onClick={() => setIsOpen(false)}>
      {PAGES.map((page) => (
        <Link key={page} to={{ app: address.app, env: address.env, page }} aria-current={page === open ? 'page' : undefined}>
          <Icon name={NAMES[page][1]} />{NAMES[page][0]}
          {page === 'publish' && changes > 0 && <b className="badge" aria-label={`${changes} not published yet`}>{changes}</b>}
        </Link>
      ))}
    </nav>
  );
  const View = viewOf(address);
  return (
    <div className="shell">
      <header className="bar">
        <span className="only-narrow"><IconButton icon="menu" label="Open the menu" onClick={() => setIsOpen(true)} /></span>
        <Menu label="Change app or environment" items={[
          ...(apps ?? []).flatMap((app) => app.envs.map((env) => ({
            label: `${app.name} / ${env.name}`,
            ...(app.slug === address.app && env.slug === address.env && { icon: 'check' as const }),
            onChoose: () => void go({ app: app.slug, env: env.slug, page: open }),
          }))),
          { label: 'All apps and environments', apart: true, onChoose: () => void go(home) },
        ]}><span className="ellipsis">{data ? `${data.app.name} / ${data.env.name}` : `${address.app} / ${address.env}`}</span><Icon name="open" size={16} /></Menu>
        <span className="grow" />
        <BarActions />
      </header>
      <div className="side">{links}</div>
      {isOpen && <Dialog className="drawer" title="In-app messages" onClose={() => setIsOpen(false)}>{links}</Dialog>}
      <main id="main" tabIndex={-1}>
        {data ? <View key={visit} data={data} />
          : error instanceof ApiError && error.code === 'not_found' ? <EmptyPage action="Show all apps" to={home}>There is no environment at this address. It may have been deleted.</EmptyPage>
          : error ? <ErrorBox error={error} onRetry={retry} /> : <Loading />}
      </main>
      <PreviewHost />
    </div>
  );
}
