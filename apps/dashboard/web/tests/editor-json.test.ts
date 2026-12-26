import './rules.ts';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { getAt, parsePath, pathText, prettyText, removeAt, setAt, syntaxProblem } from '../src/editor/json.ts';
import { EditorStore } from '../src/editor/store.ts';
import type { Json } from '../src/rules.ts';

const read = (text: string) => JSON.parse(text) as Json;
const text = (value: unknown) => JSON.stringify(value);

test('paths are written like Issue.path', () => {
  const path = ['variants', 0, 'content', 'title'];
  assert.equal(pathText(path), 'variants[0].content.title');
  assert.deepEqual(parsePath('variants[0].content.title'), path);
  assert.deepEqual(parsePath(''), []);
});

test('a change leaves the original and the untouched parts alone', () => {
  const original = read('{"a":{"b":[1,{"c":2}]},"d":{"e":1}}');
  const changed = setAt(original, ['a', 'b', 1, 'c'], 3) as Json;
  assert.equal(text(original), '{"a":{"b":[1,{"c":2}]},"d":{"e":1}}');
  assert.equal(text(changed), '{"a":{"b":[1,{"c":3}]},"d":{"e":1}}');
  assert.equal(changed.d, original.d);
});

test('a cleared field goes back to its place', () => {
  let doc = read('{"a":1,"b":2,"c":3}');
  doc = removeAt(doc, ['a']);
  assert.equal(text(doc), '{"b":2,"c":3}');
  doc = setAt(setAt(doc, ['z'], 0), ['a'], 9) as Json;
  assert.equal(text(doc), '{"a":9,"b":2,"c":3,"z":0}');
});

test('adds missing objects and replaces wrong ones', () => {
  let doc = read('{"trigger":"soon","style":null}');
  doc = setAt(setAt(doc, ['trigger', 'delayMs'], 5), ['style', 'padding', 'all'], 1) as Json;
  assert.equal(text(doc), '{"trigger":{"delayMs":5},"style":{"padding":{"all":1}}}');
});

test('removes only objects that this removal left empty', () => {
  let doc = read('{"targeting":{},"variants":[{"content":{"style":{"padding":{"all":1},"titleStyle":{}},"primaryCta":{"label":"x"}}}]}');
  const content = ['variants', 0, 'content'];
  doc = removeAt(doc, [...content, 'style', 'padding', 'all']);
  doc = removeAt(doc, [...content, 'primaryCta', 'label']);
  doc = removeAt(doc, ['targeting', 'roles']);
  assert.equal(text(doc), '{"targeting":{},"variants":[{"content":{"style":{"titleStyle":{}},"primaryCta":{}}}]}');
  doc = removeAt(doc, [...content, 'style', 'titleStyle', 'color']);
  assert.deepEqual(getAt(doc, [...content, 'style', 'titleStyle']), {});
});

test('a key named __proto__ stays a key', () => {
  let doc = read('{"trigger":{"eventParamsMatch":{"__proto__":1}}}');
  doc = setAt(doc, ['trigger', 'eventParamsMatch', '__proto__'], 2) as Json;
  doc = setAt(doc, ['trigger', 'delayMs'], 1) as Json;
  assert.equal(text(doc), '{"trigger":{"eventParamsMatch":{"__proto__":2},"delayMs":1}}');
  assert.equal(getAt({}, ['__proto__']), undefined);
  assert.equal(text(removeAt(doc, ['trigger', 'eventParamsMatch', '__proto__'])), '{"trigger":{"delayMs":1}}');
});

test('numbers JSON cannot hold are written as they were', () => {
  assert.equal(prettyText(JSON.parse('{"a":[1e999,-1e999,"x"]}')), '{\n  "a": [\n    1e999,\n    -1e999,\n    "x"\n  ]\n}');
});

test('finds where JSON breaks, the same in every browser', () => {
  for (const [json, line, column, reason] of [
    ['{"id": "a",\n oops}', 2, 2, 'Unexpected character'],
    ['{"id": "a",\n', 2, 1, 'Unexpected end of input'],
    ['{"a": "b\n"}', 1, 9, 'Control character in string'],
    ['{"a": "b', 1, 9, 'Unterminated string'],
    ['["\\x"]', 1, 3, 'Unrecognized string escape'],
    ['[1,]', 1, 4, 'Unexpected character'],
    ['{"a":1,}', 1, 8, 'Unexpected character'],
    ['[01]', 1, 3, 'Unexpected character'],
    ['{} {}', 1, 4, 'Unexpected character'],
    ['', 1, 1, 'Unexpected end of input'],
  ] as const) assert.deepEqual(syntaxProblem(json), { line, column, reason }, json);
  // Says the same as JSON.parse for every mutation of a real message.
  const valid = JSON.stringify({ id: 'a', n: [1, -2.5e3, true, null, {}, []], s: 'é\\"\n', o: { x: { y: [] } } }, null, 1);
  const parts = ['', ' ', '"', '\\', ',', ':', '{', '}', '[', ']', '1', 'e', '-', '.', 'u', '\n', '0', 'true', 'nul'];
  for (let at = 0; at <= valid.length; at++) {
    for (const part of parts) {
      for (const broken of [valid.slice(0, at) + part + valid.slice(at), valid.slice(0, at) + part + valid.slice(at + 1)]) {
        let fails = false;
        try {
          JSON.parse(broken);
        } catch (error) {
          fails = true;
          // V8 tells the line at least sometimes.
          const said = /\(line (\d+) column/.exec(String(error));
          if (said) assert.equal(syntaxProblem(broken)?.line, Number(said[1]), broken);
        }
        assert.equal(syntaxProblem(broken) !== null, fails, broken);
      }
    }
  }
});

test('the store keeps unchanged parts, checks after a pause, and knows when it changed', async () => {
  const message = read('{"id":"a","variants":[{"content":{"title":"Hi"}},{"content":{"title":"Two"}}]}');
  const store = new EditorStore(message, new Set(['b']), new Set(['old']));
  assert.equal(store.isDirty(), false);
  const checks = store.checks;
  const before = store.get();
  store.set(['id'], 'b');
  assert.notEqual(store.get(), before);
  assert.equal(store.at(['variants']), message.variants);
  assert.equal(store.checks, checks, 'no checks in the key handler');
  assert(store.isDirty());
  const idIssues = store.issuesAt('id');
  await new Promise((done) => setTimeout(done, 150));
  assert.equal(store.checks, checks + 1);
  assert.deepEqual(store.issuesAt('id').map((issue) => issue.code), ['id_taken']);
  const title = store.issuesAt('variants[0].content.title');
  store.set(['id'], 'old');
  store.flush();
  assert.deepEqual(store.issuesAt('id').map((issue) => issue.level), ['warning']);
  assert.notEqual(store.issuesAt('id'), idIssues);
  assert.equal(store.issuesAt('variants[0].content.title'), title, 'unchanged problems keep their array');
  assert.equal(store.refusal(), null);
  store.set(['id'], 'a');
  assert.equal(store.isDirty(), false);

  // Input that cannot be used moves with its variant, and goes with it.
  store.hold(['variants', 1, 'weight'], 'many');
  store.insertVariant({ content: {} }, 0);
  assert.deepEqual([...store.unused.keys()], ['variants[2].weight']);
  store.removeItem(['variants'], 2);
  assert.equal(store.unused.size, 0);
  store.dispose();
});
