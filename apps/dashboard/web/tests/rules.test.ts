// The rules of the page are Dart compiled to JavaScript, where 1.0 and 1 are the same number. This asks public/rules.js
// about every sample what flutter/test/rules/expected_test.dart asks the same Dart code on the Dart VM, and compares.
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInThisContext } from 'node:vm';
import * as rules from '../src/rules.ts';

const samples = new URL('../../samples/', import.meta.url);
const expected = JSON.parse(readFileSync(new URL('../../flutter/test/rules/expected.json', import.meta.url), 'utf8'));
// dart2js writes to `self`, which Node does not have.
Object.assign(globalThis, { self: globalThis });
const compiled = new URL('../public/rules.js', import.meta.url);
assert(existsSync(compiled), 'public/rules.js is missing. Run tool/build.sh web first.');
runInThisContext(readFileSync(compiled, 'utf8'));

/** 1 June 2026, as milliseconds. */
const NOW = 1780272000000;
/** A date in the time zone of the computer, which differs between computers. */
const LOCAL_TIME = /\d{1,2} [A-Z][a-z]{2} \d{4}, \d\d:\d\d \(UTC[^)]*\)/g;
const NUMBERS = ['16', '16.0', '-1.5', '+5', '.50', '5.', '1e3', '1E-7', '0.1', '3.5', '1e999', '9007199254740993', '0.12345678901234567890', '0x10', 'NaN', ''];

type Json = Record<string, any>;
const strings = (value: unknown): string[] => (typeof value === 'string' ? [value] : value && typeof value === 'object' ? [...new Set(Object.values(value).flatMap(strings))] : []);
const or = (ask: () => unknown) => {
  try {
    return ask();
  } catch {
    return 'throws';
  }
};

/** The same questions as `answersFor` in expected_test.dart, the way the page asks them. */
async function answersFor(text: string) {
  const document = JSON.parse(text);
  const messages = Array.isArray(document) ? document : document?.messages;
  if (!Array.isArray(messages)) return { findLoss: rules.findLoss(text) };
  const maps = messages.filter((message): message is Json => !!message && typeof message === 'object' && !Array.isArray(message));
  const reversed = [...messages].reverse();
  const texts = strings(document);
  return {
    findLoss: rules.findLoss(text),
    checkAll: or(() => rules.checkAll(messages)),
    inspect: messages.map((message) => (maps.includes(message) ? Array.from({ length: Array.isArray(message.variants) && message.variants.length ? message.variants.length : 1 }, (_, i) => or(() => rules.inspect(message, i))) : null)),
    statuses: or(() => rules.statuses(maps, NOW)),
    diffNew: or(() => rules.diff(null, document)),
    diffReversed: or(() => rules.diff(document, Array.isArray(document) ? reversed : { ...document, messages: reversed })),
    known: or(() => rules.knownValues(maps)),
    audience: await rules.checkAudience({ messages: maps, happened: { type: 'on_launch' }, person: { userId: 'user-1', platform: 'android', env: 'production', appVersion: '1.2.0', organizationId: null, roles: [], attributes: {} }, now: NOW, history: {} }),
    // The moment of a date with a zone. One without a zone is read in the zone of the computer, so its sentence says more.
    dates: Object.fromEntries(texts.flatMap((text) => { const date = rules.readDate(text); return date ? [[text, date.sentence.endsWith('(time zone of each phone)') ? date.sentence : date.milliseconds]] : []; })),
    colors: Object.fromEntries(texts.filter((text) => text.startsWith('#')).map((text) => [text, rules.colorDigits(text)])),
  };
}
/** As JSON would carry it, so that 1.0 and 1 are equal, and without the time zone. */
const plain = (value: unknown) => JSON.parse(JSON.stringify(value).replace(LOCAL_TIME, '<local time>'));

const files = (readdirSync(samples, { recursive: true }) as string[]).filter((name) => name.endsWith('.json')).sort();
test('expected.json knows every sample', () => {
  assert.deepEqual(Object.keys(expected).filter((name) => !name.startsWith('(')).sort(), files, 'Run expected_test.dart again, see the note there.');
});

for (const name of files) {
  test(`the same answers for ${name}`, async () => {
    assert.deepEqual(plain(await answersFor(readFileSync(new URL(name, samples), 'utf8'))), expected[name]);
  });
}

test('the same fields and numbers', () => {
  assert.deepEqual(plain(rules.messageFields()), expected['(fields)']);
  assert.deepEqual(Object.fromEntries(NUMBERS.map((text) => [text, [rules.parseNumber(text), rules.parseNumber(text, true)]])), expected['(numbers)']);
});
