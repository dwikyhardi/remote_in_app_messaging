import { Component, StrictMode, useLayoutEffect, useRef, type ReactNode } from 'react';
import { createRoot } from 'react-dom/client';
import { start, useDashboard } from './dashboard.ts';
import { Dialogs, Notices } from './dialogs.tsx';
import { LoginPage, SetupPage } from './pages/account.tsx';
import { AppsPage } from './pages/apps.tsx';
import { Shell } from './shell.tsx';
import { ErrorBox, Loading } from './ui.tsx';
import './styles.css';

function App() {
  const { session, startError, address, visit, keepPage } = useDashboard();
  const isFirst = useRef(true);
  // Screen readers and the keyboard go on at the top of the page that opened.
  useLayoutEffect(() => {
    if (isFirst.current) return void (isFirst.current = false);
    scrollTo(0, 0);
    document.getElementById('main')?.focus({ preventScroll: true });
  }, [visit]);
  if (startError) return <main className="lonely"><ErrorBox error={startError} onRetry={start} /></main>;
  if (!session) return <main className="lonely"><Loading /></main>;
  if (session.setupRequired) return <SetupPage />;
  return (
    <>
      {!session.user && <LoginPage again={keepPage} />}
      {/* Stays below the login screen when the login ended, with everything that was typed. */}
      {(session.user || keepPage) && <div hidden={!session.user}>{address.page ? <Shell address={address} visit={visit} /> : <AppsPage key={visit} />}</div>}
    </>
  );
}

/** Says so instead of an empty page when something goes wrong while drawing. */
class Safe extends Component<{ children: ReactNode }, { error: Error | null }> {
  override state = { error: null as Error | null };
  static getDerivedStateFromError = (error: Error) => ({ error });
  override render() {
    return this.state.error ? <main className="lonely"><ErrorBox error={new Error(`This page stopped working: ${this.state.error.message}`)} onRetry={() => location.reload()} /></main> : this.props.children;
  }
}

createRoot(document.getElementById('root')!).render(<StrictMode><Safe><App /><Dialogs /><Notices /></Safe></StrictMode>);
void start();
