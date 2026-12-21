const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const two = (number: number) => String(number).padStart(2, '0');

/** Such as `UTC`, `UTC+7` or `UTC-3:30`. */
export function formatOffset(date: Date): string {
  const offset = -date.getTimezoneOffset();
  if (!offset) return 'UTC';
  const minutes = Math.abs(offset);
  return `UTC${offset < 0 ? '-' : '+'}${Math.floor(minutes / 60)}${minutes % 60 ? `:${two(minutes % 60)}` : ''}`;
}

/** A time the server sent, in this browser's time zone, such as `20 Dec 2026, 14:05 (UTC+7)`. */
export function formatTime(time: string): string {
  const date = new Date(time);
  return `${date.getDate()} ${MONTHS[date.getMonth()]} ${date.getFullYear()}, ${two(date.getHours())}:${two(date.getMinutes())} (${formatOffset(date)})`;
}

/** `1 message`, `2 messages`. */
export const count = (number: number, one: string, many = `${one}s`) => `${number} ${number === 1 ? one : many}`;

/** `12345` as `12,345`. */
export const formatNumber = (number: number) => number.toLocaleString('en-US');

/** `My Shop!` as `my-shop`. */
export const slugOf = (name: string) => name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 63);
