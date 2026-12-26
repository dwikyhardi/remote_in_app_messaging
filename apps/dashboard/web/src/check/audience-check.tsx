// "Who will see this?": a form about one person, and what the package's own engine answers for raw messages.
// The boxes own what is typed and write it into one Form, so a key press draws nothing again. The check runs once
// typing pauses, because it takes long for many messages.
import { memo, useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import { Button, Check, Choice, Fold, Icon, IconButton, Select, Switch, TextInput, type IconName } from '../controls.tsx';
import { notify } from '../dialogs.tsx';
import { ListBox } from '../editor/inputs.tsx';
import { formatOffset } from '../format.ts';
import { Blocks, useShown, type Block } from '../list.tsx';
import { triggerNames } from '../messages.ts';
import { checkAudience, knownValues, parseNumber, type Answer, type Json, type Known, type MessageAnswer } from '../rules.ts';
import { Section } from '../ui.tsx';
import { isUsable, newForm, questionOf, type Detail, type Form, type Kind, type Trigger } from './question.ts';

// shortcut: each answer sends every message to the Dart rules again, about 56 ms at 500 messages
// (262 ms on a 4x slower CPU), once per pause, never per key. Keep the read messages on the Dart side if apps get that big.
const PAUSE = 150;

/** `env` is what the app of this person most likely reports as its environment. */
export function AudienceCheck({ messages, env }: { messages: Json[]; env: string }) {
  const known = useMemo(() => knownValues(messages), [messages]);
  const [form] = useState(() => newForm(env));
  /** Undefined until the first answer, null while a box is marked wrong. */
  const [answer, setAnswer] = useState<Answer | null>();
  const latest = useRef(messages);
  const asking = useRef<{ turn: number; timer?: ReturnType<typeof setTimeout> }>({ turn: 0 });
  const run = useCallback(async () => {
    clearTimeout(asking.current.timer);
    const turn = ++asking.current.turn;
    const question = questionOf(form, latest.current);
    try {
      const answer = question && (await checkAudience(question));
      // A later change may already have asked again.
      if (turn === asking.current.turn) setAnswer(answer);
    } catch (error) {
      if (turn === asking.current.turn) notify((error as Error).message, true);
    }
  }, [form]);
  const ask = useCallback(() => {
    clearTimeout(asking.current.timer);
    asking.current.timer = setTimeout(run, PAUSE);
  }, [run]);
  useEffect(() => {
    latest.current = messages;
    void run();
  }, [messages, run]);
  useEffect(() => () => (clearTimeout(asking.current.timer), void asking.current.turn++), []);
  return (
    <div className="check">
      <PersonForm form={form} known={known} ask={ask} />
      <div className="check-answer">
        {answer !== undefined && <Headline answer={answer} />}
        {answer && <Details answer={answer} />}
      </div>
    </div>
  );
}

interface Parts { form: Form; known: Known; ask: () => void }

// Drawn again only when the messages change, never for a new answer.
const PersonForm = memo(function PersonForm(parts: Parts) {
  return (
    <div className="check-form">
      <WhatHappens {...parts} />
      <ThisPerson {...parts} />
      <PastMessages {...parts} />
    </div>
  );
});

const KINDS: [Kind, string][] = [['text', 'Text'], ['number', 'Number'], ['flag', 'True or false'], ['empty', 'Empty']];
let keys = 0;

function WhatHappens({ form, known, ask }: Parts) {
  const [trigger, setTrigger] = useState(form.trigger);
  const [details, setDetails] = useState(form.details);
  const change = (next: Detail[]) => (setDetails(next), (form.details = next));
  return (
    <Section title="What happens">
      <Choice legend="What happens" quiet value={trigger} options={triggerNames() as [Trigger, string][]} onChange={(type) => (setTrigger(type), (form.trigger = type), ask())} />
      {trigger === 'on_route' && <TextInput key="route" label="Screen path" help="Exactly as the app reports it, such as /home." options={known.routes} autoCapitalize="none" spellCheck={false} defaultValue={form.route} onChange={(e) => ((form.route = e.target.value), ask())} />}
      {trigger === 'on_event' && <>
        <TextInput key="event" label="Event name" options={known.events} autoCapitalize="none" spellCheck={false} defaultValue={form.event} onChange={(e) => ((form.event = e.target.value), ask())} />
        {details.map((detail) => <DetailFields key={detail.key} detail={detail} known={known} ask={ask} onRemove={() => (change(details.filter((other) => other !== detail)), ask())} />)}
        <div><Button kind="text" icon="add" onClick={() => change([...details, { key: keys++, name: '', kind: 'text', text: '', flag: true }])}>Add event detail</Button></div>
      </>}
      <When form={form} ask={ask} />
    </Section>
  );
}

function DetailFields({ detail, known, ask, onRemove }: { detail: Detail; known: Known; ask: () => void; onRemove: () => void }) {
  const [kind, setKind] = useState(detail.kind);
  const [flag, setFlag] = useState(detail.flag);
  const typed = (e: { target: { value: string } }) => ((detail.text = e.target.value), ask());
  return (
    <div className="check-detail" role="group" aria-label="Event detail">
      <div className="check-detail-fields">
        <TextInput label="Detail name" options={known.params} autoCapitalize="none" spellCheck={false} defaultValue={detail.name} onChange={(e) => ((detail.name = e.target.value), ask())} />
        <Select label="Kind of value" options={KINDS} value={kind} onChange={(chosen) => (setKind(chosen), (detail.kind = chosen), ask())} />
        {kind === 'text' ? <TextInput key="text" label="Value" options={known.paramTexts} defaultValue={detail.text} onChange={typed} />
          : kind === 'number' ? <NumberValue detail={detail} onChange={typed} />
          : kind === 'flag' ? <Switch checked={flag} onChange={(e) => (setFlag(e.target.checked), (detail.flag = e.target.checked), ask())}>{flag ? 'Value: true' : 'Value: false'}</Switch>
          : null}
      </div>
      <IconButton icon="trash" label="Remove this event detail" onClick={onRemove} />
    </div>
  );
}

function NumberValue({ detail, onChange }: { detail: Detail; onChange: (e: { target: { value: string } }) => void }) {
  const [isBad, setIsBad] = useState(() => !isUsable(detail));
  return <TextInput key="number" label="Value" spellCheck={false} defaultValue={detail.text} error={isBad ? 'Write a number, such as 5 or 2.5.' : undefined} onChange={(e) => (onChange(e), setIsBad(!isUsable(detail)))} />;
}

/** A native date box and time box. Both empty means the moment of each check. */
function When({ form, ask }: { form: Form; ask: () => void }) {
  const day = useRef<HTMLInputElement>(null);
  const time = useRef<HTMLInputElement>(null);
  const [when, setWhen] = useState(form.when);
  const help = useId();
  const wrong = useId();
  // Runs on every key too: browsers say nothing while a date is half typed.
  const read = () => {
    const [d, t] = [day.current!, time.current!];
    // A day alone starts at its beginning, like a date written without a time.
    if (d.value && !t.value && !t.validity.badInput) t.value = '00:00';
    const isEmpty = !d.value && !t.value && !d.validity.badInput && !t.validity.badInput;
    const moment = d.value && t.value ? new Date(`${d.value}T${t.value}`).getTime() : NaN;
    use(isEmpty ? undefined : Number.isNaN(moment) ? null : moment);
  };
  const use = (next: Form['when']) => {
    if (next === form.when) return;
    form.when = next;
    setWhen(next);
    ask();
  };
  // Each part of a native box empties on its own, so one button empties both.
  const clear = () => {
    day.current!.value = time.current!.value = '';
    use(undefined);
    day.current!.focus();
  };
  const now = new Date();
  const box = { describedBy: when === null ? `${help} ${wrong}` : help, ...(when === null && { 'aria-invalid': true as const }), onChange: read, onKeyUp: read, onBlur: read };
  return (
    <div className="check-when">
      <div className="row">
        <TextInput ref={day} type="date" label="Date and time" {...box} />
        <TextInput ref={time} type="time" label="Time" {...box} />
        {when !== undefined && <Button kind="text" aria-label="Clear Date and time" onClick={clear}>Clear</Button>}
      </div>
      <small id={help}>Empty means now. Uses the time zone of this browser ({formatOffset(typeof when === 'number' ? new Date(when) : now)}).</small>
      {when === null && <small id={wrong} className="error" role="alert">Fill in the whole date, or clear it.</small>}
    </div>
  );
}

function ThisPerson({ form, known, ask }: Parts) {
  const text = (name: 'userId' | 'platform' | 'env' | 'version' | 'organization') => ({
    defaultValue: form[name], autoCapitalize: 'none', spellCheck: false,
    onChange: (e: { target: { value: string } }) => ((form[name] = e.target.value), ask()),
  });
  return (
    <Section title="This person">
      <TextInput label="User id" options={known.userIds} {...text('userId')} />
      <TextInput label="Phone system" options={known.platforms} {...text('platform')} />
      <TextInput label="Environment" help="The name the app reports, such as production." options={known.envs} {...text('env')} />
      <TextInput label="App version" {...text('version')} />
      <TextInput label="Organization" help="Empty means none." options={known.organizations} {...text('organization')} />
      <ListBox label="Roles" hint="None" suggestions={known.roles} value={form.roles} onValue={(roles) => ((form.roles = (roles ?? []) as string[]), ask())} />
      {known.attributes.length > 0 && <p>What your own rules ask for:</p>}
      {known.attributes.map(([name, values]) => (
        <ListBox key={name} label={name} hint="Your app reports nothing" suggestions={values} value={form.attributes.get(name) ?? []} onValue={(reported) => (form.attributes.set(name, (reported ?? []) as string[]), ask())} />
      ))}
    </Section>
  );
}

function PastMessages({ form, known, ask }: Parts) {
  // Hundreds of messages would take long to draw at once.
  const { rows, end } = useShown(known.ids);
  return (
    <Section>
      <Fold title="This person's history" note="A new phone, unless you change it">
        {rows.map((id) => <PastMessage key={id} id={id} form={form} ask={ask} />)}
        {end}
      </Fold>
    </Section>
  );
}

function PastMessage({ id, form, ask }: { id: string; form: Form; ask: () => void }) {
  const past = () => form.history.get(id) ?? { impressions: 0, dismissed: false };
  const [isBad, setIsBad] = useState(false);
  const [dismissed, setDismissed] = useState(() => past().dismissed);
  return (
    <div className="check-past">
      <h3>{id}</h3>
      <TextInput label={`Times ${id} was shown`} inputMode="numeric" defaultValue={String(past().impressions)} error={isBad ? 'Write 0 or a whole number.' : undefined} onChange={(e) => {
        const times = parseNumber(e.target.value, true);
        const isWhole = times !== null && times >= 0;
        setIsBad(!isWhole);
        form.history.set(id, { ...past(), impressions: isWhole ? times : 0 });
        ask();
      }} />
      <Check checked={dismissed} aria-label={`${id} was closed without tapping a button`} onChange={(e) => {
        setDismissed(e.target.checked);
        form.history.set(id, { ...past(), dismissed: e.target.checked });
        ask();
      }}>Closed without tapping a button</Check>
    </div>
  );
}

function describe({ index, total, title }: NonNullable<Answer['variant']>) {
  if (index === null) return `It has ${total} variants. The phone keeps the variant this person saw first.`;
  const named = title ? `: "${title}"` : '';
  return total === 1 ? `It has one variant${named}.` : `Variant ${index + 1} of ${total}${named}.`;
}

/** The one thing people come for, read out again whenever it changes. */
function Headline({ answer }: { answer: Answer | null }) {
  const shown = answer?.messages.find((message) => message.shows);
  const variant = answer?.variant;
  return (
    <div className={shown ? 'check-headline seen' : 'check-headline'} role="status">
      <Icon name={shown ? 'eye' : 'hidden'} />
      <div>
        <h2>{!answer ? 'Correct the marked field first.' : shown ? `This person sees "${shown.name}".` : 'This person sees no message.'}</h2>
        {variant && <p>{describe(variant)}</p>}
        {variant && variant.delay > 0 && <p>It appears after {variant.delay / 1000} seconds.</p>}
      </div>
    </div>
  );
}

const Entry = ({ message, icon }: { message: MessageAnswer; icon: IconName }) => (
  <div className="check-entry">
    <Icon name={icon} />
    <div>
      <h3>{message.name}</h3>
      {message.title && <small>{message.title}</small>}
      {message.reasons.map((reason, i) => <p key={i}>{reason}</p>)}
    </div>
  </div>
);

/** The other messages, as one list that grows while people scroll. */
function Details({ answer }: { answer: Answer }) {
  const others = answer.messages.map((message, i) => ({ message, key: `message ${i}` })).filter(({ message }) => !message.shows);
  const later = others.filter(({ message }) => message.fits);
  const hidden = others.filter(({ message }) => !message.fits);
  const blocks: Block[] = [
    ...(later.length ? [{ key: 'later', node: () => <div className="check-part"><h2>Would fit too, but come later in the list</h2><p>Only the first message that fits gets its turn.</p></div> }] : []),
    ...later.map(({ message, key }) => ({ key, node: () => <Entry message={message} icon="clock" /> })),
    ...(hidden.length ? [{ key: 'hidden', node: () => <div className="check-part"><h2>Do not show, and why</h2></div> }] : []),
    ...hidden.map(({ message, key }) => ({ key, node: () => <Entry message={message} icon="block" /> })),
  ];
  return <div className="check-list"><Blocks blocks={blocks} /></div>;
}
