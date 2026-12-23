// Which page is open: the part of the browser address after `#`.

export const PAGES = ['messages', 'check', 'publish', 'history', 'delivery', 'settings'] as const;
export type PageName = (typeof PAGES)[number];

export interface Address {
  app: string;
  env: string;
  /** `new` is a message that is not saved yet, and empty is the list of apps. */
  page: PageName | 'new' | '';
  /** A message id, a version number, or the layout of a new message. */
  item?: string;
}

/** The list of apps and environments. */
export const home: Address = { app: '', env: '', page: '' };

// Browsers drop these from a path.
const isLostInPath = (item: string | null | undefined) => item === '.' || item === '..';

/** Reads what comes after `#`. People may have typed it or cut it off; anything unknown opens the closest page that exists. */
export function parseAddress(hash: string): Address {
  const [path = '', search = ''] = hash.replace(/^#/, '').split(/\?(.*)/s);
  let parts: string[];
  try {
    parts = path.split('/').filter(Boolean).map(decodeURIComponent);
  } catch {
    return home; // Broken percent signs.
  }
  const [app, env, page, item] = parts;
  if (!app || !env) return home;
  const query = new URLSearchParams(search);
  const at = (page: Address['page'], item?: string | null): Address => (item == null ? { app, env, page } : { app, env, page, item });
  if (page === 'messages' && parts.length === 4) return item === 'new' && !query.has('id') ? at('new', query.get('layout')) : at('messages', item);
  if (page === 'messages' && parts.length === 3 && isLostInPath(query.get('id'))) return at('messages', query.get('id'));
  if (page === 'history' && parts.length === 4 && /^\d+$/.test(item!)) return at('history', String(Number(item)));
  return at(PAGES.includes(page as PageName) ? (page as PageName) : 'messages');
}

/** The address as a link, such as `#/shop/production/messages`. */
export function hrefOf({ app, env, page, item }: Address): string {
  if (!page) return '#/';
  const start = `#/${encodeURIComponent(app)}/${encodeURIComponent(env)}`;
  if (page === 'new') return `${start}/messages/new${item === undefined ? '' : `?layout=${encodeURIComponent(item)}`}`;
  if (item === undefined) return `${start}/${page}`;
  if (isLostInPath(item)) return `${start}/${page}?id=${item}`;
  // `messages/new` is the page for a new message.
  return `${start}/${page}/${encodeURIComponent(item)}${page === 'messages' && item === 'new' ? '?id=' : ''}`;
}
