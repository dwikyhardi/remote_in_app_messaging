import assert from 'node:assert/strict';
import { test } from 'node:test';
import { home, hrefOf, parseAddress, type Address } from '../src/address.ts';

const at = (page: Address['page'], item?: string): Address => ({ app: 'shop', env: 'production', page, ...(item !== undefined && { item }) });

test('an address survives a round trip', () => {
  for (const address of [
    home, at('messages'), at('messages', 'summer sale/ä?#%'), at('messages', 'new'), at('messages', '.'), at('messages', '..'), at('new'), at('new', 'bottom_sheet'),
    at('check'), at('publish'), at('history'), at('history', '12'), at('delivery'), at('settings'),
  ]) assert.deepEqual(parseAddress(hrefOf(address)), address, hrefOf(address));
});

test('anything else opens the closest page', () => {
  const open = (hash: string) => parseAddress(hash);
  for (const hash of ['', '#', '#/', '#/shop', '#/%E0%A4%A/x', '#//']) assert.deepEqual(open(hash), home, hash);
  for (const hash of ['#/shop/production', '#/shop/production/', '#/shop/production/nothing', '#/shop/production/nothing/else']) assert.deepEqual(open(hash), at('messages'), hash);
  assert.deepEqual(open('#/shop/production/history/x'), at('history'));
  assert.deepEqual(open('#/shop/production/settings/more'), at('settings'));
});
