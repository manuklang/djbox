// Renders build/icon.svg to build/icon.png (1024x1024) with Playwright/Chromium.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';

let pw;
try { pw = await import('playwright'); } catch {
  pw = createRequire(path.join(execSync('npm root -g').toString().trim(), 'x.js'))('playwright');
}
const svg = fs.readFileSync('build/icon.svg', 'utf8');
const browser = await pw.chromium.launch();
const page = await browser.newPage({ viewport: { width: 1024, height: 1024 } });
await page.setContent(`<html><body style="margin:0;background:transparent">${svg}</body></html>`);
await page.locator('svg').screenshot({ path: 'build/icon.png', omitBackground: true });
await browser.close();
console.log('build/icon.png written');
