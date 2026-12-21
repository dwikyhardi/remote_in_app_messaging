import './rules.ts';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { count, formatNumber, formatOffset, slugOf } from '../src/format.ts';
import { readDate } from '../src/rules.ts';

test('words for dates, numbers and short names', () => {
  const at = (minutesBehindUtc: number) => ({ getTimezoneOffset: () => minutesBehindUtc }) as Date;
  assert.equal(formatOffset(at(-420)), 'UTC+7');
  assert.equal(formatOffset(at(210)), 'UTC-3:30');
  assert.equal(formatOffset(at(0)), 'UTC');
  assert.equal(readDate('soon'), null);
  assert.equal(readDate('2026-12-20T14:05:00')!.text, '2026-12-20 14:05, in the time zone of each phone');
  assert.equal(formatNumber(1234567), '1,234,567');
  assert.equal(count(1, 'message'), '1 message');
  assert.equal(count(2, 'message'), '2 messages');
  assert.equal(slugOf('  My Shop! (EU) '), 'my-shop-eu');
});
