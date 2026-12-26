import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

const src = new URL('../src/', import.meta.url);
const files = (readdirSync(src, { recursive: true }) as string[]).filter((file) => /\.tsx?$/.test(file)).map((file) => [file, readFileSync(new URL(file, src), 'utf8')] as const);

test('buttons and boxes come from controls.tsx, so all have one size and style', () => {
  for (const [file, text] of files) if (file !== 'controls.tsx') assert.doesNotMatch(text, /<(button|input|select|textarea)\b/, file);
});

test('texts from messages can never become HTML, a link or a picture', () => {
  for (const [file, text] of files) {
    assert.doesNotMatch(text, /dangerouslySetInnerHTML|innerHTML|insertAdjacentHTML|document\.write|\beval\(|new Function/, file);
    // Only fixed addresses and those of the dashboard itself, which hrefOf and the preview make.
    for (const [, value] of text.matchAll(/\b(?:href|src|srcDoc|formAction)=\{([^}]*)\}/g)) assert.match(value!, /^(hrefOf\(to\)|PREVIEW)$/, `${file}: ${value}`);
  }
});
