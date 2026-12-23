import './rules.ts';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { Draft } from '../src/api.ts';
import { factsOf, fitsFilter, freeId, isOn, layoutNames, layoutOf, messagesOf, newMessage, noFilter, publishedOnlyIds, takenIds, titleOf, triggerOf } from '../src/messages.ts';
import { exactText, inspect, type Json } from '../src/rules.ts';

const draft = (messages: Json[], published?: Json[]): Draft => ({
  draftRev: 1, settings: { version: 1 }, messages: messages.map((json) => ({ id: json.id as string, rev: 1, json, issues: [] })),
  published: published ? { number: 1, publishedAt: '2026-01-01T00:00:00Z', document: { version: 1, messages: published } } : null,
});

test('a new message of every layout loads in apps', () => {
  for (const [layout] of layoutNames()) assert.deepEqual(inspect(newMessage(layout, 'x'), 0).issues.filter((issue) => issue.level === 'error'), [], layout);
});

test('helpers survive broken messages', () => {
  for (const broken of [{}, { variants: 1 }, { variants: [null, 3, {}, { content: [] }, { content: { title: 5, body: '  ' } }] }, { trigger: 'soon' }, { trigger: [] }] as Json[]) {
    assert.equal(titleOf(broken), '');
    assert(!fitsFilter({ ...noFilter, text: 'x' }, broken, 'draft'));
  }
  assert.equal(triggerOf({ trigger: 'soon' }), null);
  assert.deepEqual(messagesOf([{ id: 'a' }, 1, null, []]), [{ id: 'a' }]);
  assert.deepEqual(messagesOf('text'), []);
});

test('fields left out count as their default', () => {
  assert.equal(layoutOf({}), 'modal');
  assert.equal(triggerOf({}), 'on_launch');
  assert.equal(triggerOf({ trigger: {} }), 'on_launch');
  assert(isOn({}) && isOn({ enabled: null }) && !isOn({ enabled: false }));
});

test('finds a free id', () => {
  assert.equal(freeId('a', new Set()), 'a');
  assert.equal(freeId('a', new Set(['a', 'a-2'])), 'a-3');
});

test('a draft says what is taken, changed and live', () => {
  const now = draft([{ id: 'a', enabled: false, variants: [{}] }, { id: 'b' }], [{ id: 'a', variants: [{}] }, { id: 'gone', endAt: '2020-01-01T00:00:00Z', variants: [{}] }]);
  const facts = factsOf(now);
  assert.equal(facts.changes, 3); // One changed, one added, one removed.
  assert.deepEqual([...facts.changed], ['a']);
  assert.deepEqual([...facts.statuses], [['a', 'live'], ['gone', 'ended']]);
  assert.deepEqual([...takenIds(now)].sort(), ['a', 'b', 'gone']);
  assert.deepEqual([...publishedOnlyIds(now)], ['gone']);
  assert.equal(factsOf(draft([])).changes, 0);
});

test('a number JSON cannot hold is not turned into null', () => {
  assert.equal(exactText(JSON.parse('{"a":[1e999,-1e999,1.5,"1e999"]}')), '{"a":[1e999,-1e999,1.5,"1e999"]}');
});

test('what follows from a draft is worked out once, and again after a minute for the clock', (t) => {
  const now = draft([{ id: 'a' }], [{ id: 'a', endAt: '2020-01-01T00:00:00Z' }]);
  const first = factsOf(now);
  assert.equal(factsOf(now), first);
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() + 61_000 });
  assert.notEqual(factsOf(now), first);
  assert.deepEqual(factsOf(now).statuses, first.statuses);
});
