// For tests that need the compiled rules but no browser.
import { readFileSync } from 'node:fs';
import { runInThisContext } from 'node:vm';

runInThisContext(readFileSync(new URL('../public/rules.js', import.meta.url), 'utf8'), 'rules.js');
