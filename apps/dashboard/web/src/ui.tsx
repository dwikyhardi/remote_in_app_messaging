// The parts pages are made of.
import type { AnchorHTMLAttributes, MouseEvent, ReactNode } from 'react';
import { hrefOf, type Address } from './address.ts';
import { Button, Icon, IconButton, LinkButton, type IconName } from './controls.tsx';
import { go } from './dashboard.ts';
import { notify } from './dialogs.tsx';

/** Stays in this page unless the user asks for a new tab or window. */
const follow = (to: Address) => (event: MouseEvent) => {
  if (event.button || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  void go(to);
};
/** A link to another page of the dashboard. It asks first when that would lose unsaved changes. */
export const Link = ({ to, ...rest }: AnchorHTMLAttributes<HTMLAnchorElement> & { to: Address }) => <a {...rest} href={hrefOf(to)} onClick={follow(to)} />;
/** The same, as a button. */
export const ButtonLink = ({ to, ...rest }: { to: Address; kind?: 'plain' | 'primary' | 'tonal' | 'text'; icon?: IconName; children: ReactNode }) => <LinkButton {...rest} href={hrefOf(to)} onClick={follow(to)} />;

export const Loading = () => <p className="loading" role="status"><span className="spin" />Loading…</p>;
export const ErrorBox = ({ error, onRetry }: { error: Error; onRetry?: () => void }) => (
  <div className="error-box"><p role="alert">{error.message}</p>{onRetry && <Button kind="primary" onClick={onRetry}>Try again</Button>}</div>
);
/** A highlighted line of text: a notice, a warning or an error. */
export const Notice = ({ isError, action, children }: { isError?: boolean; action?: ReactNode; children: ReactNode }) => (
  <div className={isError ? 'notice error' : 'notice'} role={isError ? 'alert' : 'status'}><Icon name={isError ? 'error' : 'info'} /><div>{children}</div>{action}</div>
);
/** A page with a heading. What people do with the page goes into `actions`, next to the heading. */
export const Page = ({ title, actions, children }: { title: ReactNode; actions?: ReactNode; children: ReactNode }) => (
  <div className="page">
    <header className="page-head"><h1>{title}</h1>{actions && <div className="row">{actions}</div>}</header>
    {children}
  </div>
);
/** A page with nothing to show, and where to go instead. */
export const EmptyPage = ({ children, action, to }: { children: ReactNode; action: string; to: Address }) => <div className="page"><Notice action={<ButtonLink kind="text" to={to}>{action}</ButtonLink>}>{children}</Notice></div>;
/** A card with a heading and things below each other. */
export const Section = ({ title, children, className = '' }: { title?: ReactNode; children: ReactNode; className?: string }) => <section className={`card ${className}`.trim()}>{title && <h2>{title}</h2>}{children}</section>;
/** A small label with an icon, such as the status of a message. */
export const Mark = ({ icon, tone, children }: { icon: IconName; tone?: 'strong' | 'error'; children: ReactNode }) => <span className={`mark ${tone ?? ''}`.trim()}><Icon name={icon} size={16} />{children}</span>;

/** Text people want to take somewhere else. `label` says what it is, such as `read address`. */
export function CopyBox({ text, label, onCopied }: { text: string; label: string; onCopied?: () => void }) {
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(text);
      notify(`Copied the ${label}.`);
      onCopied?.();
    } catch {
      // Browsers refuse on pages without HTTPS.
      notify('This browser did not allow copying. Select the text and copy it by hand.', true);
    }
  };
  return <div className="copy"><pre>{text}</pre><IconButton icon="copy" label={`Copy the ${label}`} onClick={copy} /></div>;
}

/** Saves a text as a file on this computer. */
export function download(name: string, text: string) {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(new Blob([text], { type: 'application/json' }));
  link.download = name;
  link.click();
  // Freed a minute later, not at once: some browsers read the file only after this returns.
  setTimeout(() => URL.revokeObjectURL(link.href), 60_000);
}
