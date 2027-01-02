// Renders the DJBOX icons from native/Resources/Icon/AppIcon.svg (Rubik from native/Resources/Fonts):
//   native/Resources/AppIcon-1024.png                      Mac app (rounded shape with margin and shadow)
//   native/iOS/Assets.xcassets/AppIcon.appiconset/…png     iPad/iPhone (full square, no transparency)
//   site/assets/icon-djbox.png                             website (Mac shape, 256 px)
//   site/assets/djbox-label.png                            label of the record on the website
//   build/icon.png                                         DJBOX (Electron)
// Usage: node scripts/make-djbox-icons.mjs   (needs Playwright/Chromium)
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const svg = fs.readFileSync(path.join(root, 'native/Resources/Icon/AppIcon.svg'), 'utf8').replace(/<!--[\s\S]*?-->/g, '');
const font = fs.readFileSync(path.join(root, 'native/Resources/Fonts/Rubik-SemiBold.ttf')).toString('base64');
const inner = svg.replace(/^<svg[^>]*>/, '').replace(/<\/svg>\s*$/, '');

const page = (body) => `<!DOCTYPE html><html><head><style>
@font-face { font-family: Rubik; font-weight: 600; src: url(data:font/ttf;base64,${font}); }
html,body { margin:0; background:transparent; } .s { position:absolute; left:0; top:0; }
</style></head><body>${body}</body></html>`;

// macOS icon grid: 824 px rounded rect at 100 px, radius ~185, soft shadow
const mac = (size) => `<svg class="s" xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 1024 1024">
  <defs><clipPath id="sq"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
  <filter id="sh" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="#000" flood-opacity="0.35"/></filter></defs>
  <rect x="100" y="100" width="824" height="824" rx="185" fill="#101032" filter="url(#sh)"/>
  <g clip-path="url(#sq)"><g transform="translate(100 100) scale(${824 / 1024})">${inner}</g></g>
  <rect x="100.5" y="100.5" width="823" height="823" rx="185" fill="none" stroke="#ffffff" stroke-opacity="0.14"/>
</svg>`;
const full = (size) => `<svg class="s" xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 1024 1024">${inner}</svg>`;
// record label: white disc, "DJ" and fader in the app's indigo
const label = (size) => `<svg class="s" xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 1024 1024">
  <defs><linearGradient id="cap2" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#8fa6ff"/><stop offset="1" stop-color="#ff7dbb"/></linearGradient></defs>
  <circle cx="512" cy="512" r="512" fill="#ffffff"/>
  <text x="512" y="560" text-anchor="middle" font-family="Rubik" font-weight="600" font-size="340" letter-spacing="-10" fill="#2d2b78">DJ</text>
  <rect x="252" y="680" width="520" height="28" rx="14" fill="#2d2b78" fill-opacity="0.18"/>
  <rect x="456" y="638" width="112" height="110" rx="30" fill="url(#cap2)"/>
  <rect x="507" y="656" width="10" height="74" rx="5" fill="#101032" fill-opacity="0.5"/>
</svg>`;

const jobs = [
  ['native/Resources/AppIcon-1024.png', mac(1024), 1024, true],
  ['build/icon.png', mac(1024), 1024, true],
  ['site/assets/icon-djbox.png', mac(256), 256, true],
  ['native/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png', full(1024), 1024, false],
  ['site/assets/djbox-label.png', label(600), 600, true],
];

const browser = await chromium.launch();
for (const [out, body, size, transparent] of jobs) {
  const p = await browser.newPage({ viewport: { width: size, height: size }, deviceScaleFactor: 1 });
  await p.setContent(page(body));
  await p.evaluate(() => document.fonts.ready);
  await p.screenshot({ path: path.join(root, out), omitBackground: transparent, clip: { x: 0, y: 0, width: size, height: size } });
  await p.close();
  console.log('wrote', out);
}
await browser.close();
