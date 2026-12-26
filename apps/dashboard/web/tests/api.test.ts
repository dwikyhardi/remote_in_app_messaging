import './rules.ts';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { api, ApiError, envApi, setLoginRequired } from '../src/api.ts';

interface Sent { url: string; init: RequestInit }
/** Answers every request with `answer` and keeps what was sent. */
function serve(answer: (sent: Sent) => Response | Promise<Response>): Sent[] {
  const sent: Sent[] = [];
  globalThis.fetch = (async (url: string, init: RequestInit) => {
    sent.push({ url, init });
    return answer(sent.at(-1)!);
  }) as typeof fetch;
  return sent;
}
const fails = (code: string, message: string | RegExp) => (error: unknown) => {
  assert(error instanceof ApiError);
  assert.equal(error.code, code);
  if (typeof message === 'string') assert.equal(error.message, message);
  else assert.match(error.message, message);
  return true;
};

test('turns an error answer into its plain message', async () => {
  const issue = { level: 'error', code: 'missing_id', path: 'messages[0].id', message: 'A message needs a text "id".' };
  serve(() => new Response(JSON.stringify({ error: { code: 'invalid', message: 'Größe fehlt.', issues: [issue] } }), { status: 422 }));
  await assert.rejects(api.apps(), (error) => fails('invalid', 'Größe fehlt.')(error) && (error as ApiError).issues[0]!.path === 'messages[0].id');
});

test('explains answers that are not from the server', async () => {
  serve(() => new Response('<h1>Bad gateway</h1>', { status: 502 }));
  await assert.rejects(api.apps(), fails('bad_answer', /502/));
  serve(() => new Response('<h1>Hotel Wi-Fi</h1>', { status: 200 }));
  await assert.rejects(api.apps(), fails('bad_answer', /Reload/));
  serve(() => Promise.reject(new TypeError('refused')));
  await assert.rejects(api.apps(), fails('offline', /cannot be reached/));
});

test('tells when the login is gone, but not for a wrong password', async () => {
  let calls = 0;
  setLoginRequired(() => calls++);
  serve(() => new Response('{"error":{"code":"wrong_credentials","message":"No."}}', { status: 401 }));
  await assert.rejects(api.apps(), fails('wrong_credentials', 'No.'));
  assert.equal(calls, 0);
  serve(() => new Response('{"error":{"code":"login_required","message":"No."}}', { status: 401 }));
  await assert.rejects(api.apps(), fails('login_required', 'No.'));
  assert.equal(calls, 1);
});

test('sends the header, encodes ids and keeps the text of an import', async () => {
  const sent = serve(({ url }) => new Response(url.includes('/import') ? '{"draftRev":2,"settings":null,"messages":[],"published":null}' : '{}'));
  const env = envApi('shop', 'production');
  const text = '{"messages": [],\n "big": 12345678901234567890, "x": 1.0}';
  await Promise.all([env.saveMessage('50%/a?b#c d', 3, { id: 'x' }), env.import(text, { replace: true, draftRev: 1 })]);
  assert.deepEqual(new Set(sent.map(({ init }) => (init.headers as Record<string, string>)['X-Requested-With'])), new Set(['iam-dashboard']));
  assert.equal(sent[0]!.url, '/api/apps/shop/envs/production/draft/messages/50%25%2Fa%3Fb%23c%20d');
  assert.equal(sent[1]!.init.body, text);
  assert.deepEqual(Object.fromEntries(new URL(sent[1]!.url, 'http://x').searchParams), { mode: 'replace', draftRev: '1' });
});

test('an id no address can hold is refused before anything is sent', async () => {
  const sent = serve(() => new Response('{}'));
  const env = envApi('shop', 'production');
  for (const id of ['.', '..']) {
    await assert.rejects(env.saveMessage(id, 1, { id: 'x' }), fails('invalid', new RegExp(`"\\${id.split('').join('\\')}"`)));
    await assert.rejects(env.deleteMessage(id, 1), fails('invalid', /does not work in web addresses/));
  }
  assert.equal(sent.length, 0);
});
