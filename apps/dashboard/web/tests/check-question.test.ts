// The question the form of "Who sees it" puts to the engine. The page itself is in check.test.ts.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInThisContext } from 'node:vm';
import { newForm, questionOf, type Detail } from '../src/check/question.ts';
import { checkAudience, exactText } from '../src/rules.ts';

// dart2js writes to `self`, and its async work waits for timers there, which Node does not have.
Object.assign(globalThis, { self: globalThis });
runInThisContext(readFileSync(new URL('../public/rules.js', import.meta.url), 'utf8'));

const detail = (name: string, kind: Detail['kind'], text = '', flag = true): Detail => ({ key: 0, name, kind, text, flag });

test('a new person opens the app now', () => {
  const question = questionOf(newForm('staging'), [], 1000)!;
  assert.deepEqual(question, {
    messages: [], happened: { type: 'on_launch' }, now: 1000, history: {},
    person: { userId: 'user-1', platform: 'android', env: 'staging', appVersion: '1.0.0', organizationId: null, roles: [], attributes: {} },
  });
});

test('trims names, leaves out details without one, and reads each kind of value', () => {
  const form = { ...newForm('production'), trigger: 'on_event' as const, event: ' paid ', organization: ' acme ', when: 5 };
  form.details = [detail(' items ', 'number', ' 3 '), detail('', 'text', 'lost'), detail('note', 'text', ' as typed '), detail('gold', 'flag', '', false), detail('gift', 'empty', 'unused')];
  const question = questionOf(form, [])!;
  assert.deepEqual(question.happened, { type: 'on_event', name: 'paid', params: { items: 3, note: ' as typed ', gold: false, gift: null } });
  assert.equal(question.person.organizationId, 'acme');
  assert.equal(question.now, 5);
});

test('a box marked wrong asks nothing, and a detail only counts for an event', () => {
  const form = { ...newForm('production'), details: [detail('items', 'number', 'three')] };
  assert.notEqual(questionOf(form, []), null);
  assert.equal(questionOf({ ...form, trigger: 'on_event' }, []), null);
  assert.equal(questionOf({ ...newForm('production'), when: null }, []), null);
});

test('names from messages such as __proto__ stay names', async () => {
  const message = { id: 'odd', targeting: { rules: [{ attribute: '__proto__', values: ['x'] }] }, trigger: { type: 'on_event', eventName: 'e', eventParamsMatch: { __proto__: 1 } }, variants: [{ content: { title: 'Hi' } }] };
  // JSON.parse keeps __proto__ as a key of its own, like a draft from the server.
  const messages = [JSON.parse(JSON.stringify(message).replace('"eventParamsMatch":{}', '"eventParamsMatch":{"__proto__":1}'))];
  const form = { ...newForm('production'), trigger: 'on_event' as const, event: 'e', details: [detail('__proto__', 'number', '1')], history: new Map([['__proto__', { impressions: 1, dismissed: false }]]) };
  form.attributes.set('__proto__', ['x']);
  const question = questionOf(form, messages)!;
  assert.match(exactText(question), /"params":\{"__proto__":1\}.*"attributes":\{"__proto__":\["x"\]\}.*"history":\{"__proto__":/);
  assert.equal((await checkAudience(question)).messages[0]!.shows, true);
  form.attributes.set('__proto__', ['y']);
  assert.deepEqual((await checkAudience(questionOf(form, messages)!)).messages[0]!.reasons, ['Only when "__proto__" is x; this person has y.']);
});
