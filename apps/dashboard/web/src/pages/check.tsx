// "Who sees it", for the drafts or for what apps read now.
import { useMemo, useState } from 'react';
import { AudienceCheck } from '../check/audience-check.tsx';
import { Choice } from '../controls.tsx';
import type { EnvData } from '../dashboard.ts';
import { messagesOf } from '../messages.ts';
import { ButtonLink, Notice, Page } from '../ui.tsx';
import './check.css';

export function CheckPage({ data }: { data: EnvData }) {
  const { draft } = data;
  const [source, setSource] = useState<'drafts' | 'published'>('drafts');
  const messages = useMemo(() => (source === 'published' ? messagesOf(draft.published?.document) : draft.messages.map((message) => message.json)), [draft, source]);
  return (
    <Page title="Who sees it" actions={<Choice legend="Which messages" quiet buttons value={source} options={[['drafts', 'Drafts'], ['published', 'Published', !draft.published]]} onChange={setSource} />}>
      {messages.length ? <AudienceCheck messages={messages} env={data.env.slug} />
        : <Notice action={<ButtonLink kind="text" to={data.to('messages')}>Go to messages</ButtonLink>}>There are no messages to check yet.</Notice>}
    </Page>
  );
}
