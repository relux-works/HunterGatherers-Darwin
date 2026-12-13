import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import http from 'node:http';
import path from 'node:path';
import { once } from 'node:events';
import { chromium, firefox, webkit } from 'playwright';

const dist = path.resolve(process.env.DIST_DIR || '../.temp/portable-dist');
const types = {
  '.html': 'text/html',
  '.js': 'text/javascript',
  '.json': 'application/json',
  '.css': 'text/css',
  '.webmanifest': 'application/manifest+json',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.woff2': 'font/woff2',
  '.svg': 'image/svg+xml'
};

// An installed release survives a cold offline navigation with an invitation query.
// A candidate whose catalog changed mid-deployment must fail without replacing the installed release.
test('offline nested installation and integrity-checked update', { timeout: 60_000 }, async (t) => {
  let broken = false;
  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://localhost');
    if (!url.pathname.startsWith('/table/')) {
      res.writeHead(404).end();
      return;
    }
    const name = url.pathname.slice('/table/'.length) || 'index.html';
    const target = path.resolve(dist, name);
    if (!target.startsWith(dist + path.sep)) {
      res.writeHead(404).end();
      return;
    }
    try {
      let bytes = await fs.readFile(target);
      if (broken && name === 'sw.js')
        bytes = bytes.toString().replace('const RELEASE="', 'const RELEASE="rejected-');
      if (broken && name === 'data/tiles.json') bytes = Buffer.concat([bytes, Buffer.from(' ')]);
      res
        .writeHead(200, {
          'Content-Type': types[path.extname(target)] || 'application/octet-stream',
          'Cache-Control': 'no-store'
        })
        .end(bytes);
    } catch {
      res.writeHead(404).end();
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  const base = 'http://127.0.0.1:' + server.address().port + '/table/';
  const engine = { chromium, firefox, webkit }[process.env.TUNDRA_BROWSER || 'chromium'];
  assert.ok(engine, 'TUNDRA_BROWSER must be chromium, firefox or webkit');
  const browser = await engine.launch();
  t.after(() => browser.close());
  const context = await browser.newContext();
  let page = await context.newPage();
  await Promise.race([
    new Promise((_, reject) => page.once('pageerror', reject)),
    (async () => {
      await page.goto(base);
      await page.waitForFunction(() => !!navigator.serviceWorker.controller, null, { timeout: 20_000 });
    })()
  ]);
  const original = await page.evaluate(() => caches.keys());
  assert.equal(original.filter((k) => k.startsWith('tundra-clans:/table/:')).length, 1);
  broken = true;
  const outcome = await page.evaluate(async () => {
    const reg = await navigator.serviceWorker.getRegistration();
    const update = new Promise((resolve) => {
      reg.addEventListener(
        'updatefound',
        () => {
          const candidate = reg.installing;
          candidate.addEventListener('statechange', () => {
            if (candidate.state === 'redundant' || candidate.state === 'installed')
              resolve(candidate.state);
          });
        },
        { once: true }
      );
    });
    await reg.update();
    return update;
  });
  assert.equal(outcome, 'redundant');
  assert.deepEqual(await page.evaluate(() => caches.keys()), original);
  await page.close();
  await context.setOffline(true);
  page = await context.newPage();
  await page.goto(base + '?room=ZXJLK2');
  const result = await page.evaluate(async () => {
    const catalog = await (await fetch('./data/tiles.json')).json();
    const { createGame, legalPlacements } = await import('./engine/index.js');
    const game = createGame({ mode: 'hg-classic', players: ['A', 'B'], seed: 42, tiles: catalog });
    const manifest = await (await fetch('./manifest.webmanifest')).json();
    const icons = await Promise.all(manifest.icons.map(async (icon) => (await fetch(icon.src)).ok));
    const painting = new Image();
    painting.src = './northern/' + catalog.tiles[0].id + '.png';
    await painting.decode();
    const overview = new Image();
    overview.src = './northern-preview.png';
    await overview.decode();
    return {
      painting: [painting.naturalWidth, painting.naturalHeight, overview.naturalWidth],
      title: document.title,
      tiles: catalog.tiles.length,
      canPlay: legalPlacements(game).length > 0,
      icons
    };
  });
  assert.deepEqual(result.painting, [432, 432, 1080]);
  assert.match(result.title, /Tundra Clans/i);
  assert.equal(result.tiles, 97);
  assert.equal(result.canPlay, true);
  assert.deepEqual(result.icons, [true, true]);
});
