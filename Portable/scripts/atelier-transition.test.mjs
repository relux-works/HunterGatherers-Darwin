import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import { once } from 'node:events';
import { chromium, firefox, webkit } from 'playwright';
import { createRoomServer } from './server.mjs';
import { createGame, exportGame } from '../engine/index.js';

const finalTurn = await fs.readFile(
  new URL('../engine/tests/fixtures/atelier-7383-last.json', import.meta.url),
  'utf8'
);

function observe() {
  const sources = new WeakMap(),
    c = CanvasRenderingContext2D.prototype,
    draw = c.drawImage,
    clear = c.clearRect;
  window.plateFrames = [];
  window.decodedPlates = new Set();
  c.clearRect = function (...args) {
    if (this.canvas.id === 'board')
      window.plateFrames.push({ counts: {}, detail: 0, preview: 0, figures: 0, camps: 0 });
    return clear.apply(this, args);
  };
  c.drawImage = function (image, ...args) {
    const src = image.currentSrc || image.src || sources.get(image);
    if (src) {
      sources.set(this.canvas, src);
      const pathname = new URL(src).pathname;
      if (!this.canvas.id && image.src && /\/atelier\/(aurora|ochre|summer|snow)\//.test(pathname))
        window.decodedPlates.add(pathname);
      const frame = window.plateFrames[window.plateFrames.length - 1];
      if (frame && this.canvas.id === 'board' && pathname.includes('/atelier/tokens/'))
        frame.figures++;
      if (
        frame &&
        this.canvas.id === 'board' &&
        pathname.endsWith('/atelier/overlays/winter-camp.svg')
      )
        frame.camps++;
      if (
        frame &&
        this.canvas.id === 'board' &&
        args[args.length - 1] === 0.984 &&
        args[args.length - 2] === 0.984 &&
        !pathname.includes('/overlays/')
      ) {
        const match = /\/(?:atelier\/|atelier-previews\/)(aurora|ochre|snow|summer)(?:\/|\.)/.exec(
          pathname
        );
        const family = match?.[1] || 'other';
        frame.counts[family] = (frame.counts[family] || 0) + 1;
        if (match) frame[pathname.includes('/atelier-previews/') ? 'preview' : 'detail']++;
      }
      if (this.canvas.id === 'hand') {
        window.heldFamily = pathname;
        window.heldPixels = args.length === 8 ? args[2] : image.width;
        window.handCell = args.length === 8 ? args.slice(0, 4) : null;
        window.handTransform = this.getTransform().toJSON();
      }
    }
    return draw.apply(this, arguments);
  };
}

async function fixture(t) {
  const dist = process.env.TUNDRA_TEST_DIST;
  assert.ok(dist);
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'tc-family-transition-')),
    server = createRoomServer({ dist, dataDir: dir });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    await fs.rm(dir, { recursive: true, force: true });
  });
  const browser = await { chromium, firefox, webkit }[
    process.env.TUNDRA_BROWSER || 'chromium'
  ].launch();
  t.after(() => browser.close());
  const context = await browser.newContext({
    locale: 'en',
    viewport: { width: 1350, height: 850 },
    deviceScaleFactor: 2,
    reducedMotion: 'reduce',
    serviceWorkers: 'block'
  });
  const page = await context.newPage();
  page.setDefaultTimeout(7500);
  await page.addInitScript(observe);
  return { page, context, base: 'http://127.0.0.1:' + server.address().port + '/' };
}
async function open(page, base, record, scheme) {
  await page.goto(base);
  await page.evaluate(
    ({ record, scheme }) => {
      localStorage.setItem('tundra.local.v1', record);
      localStorage.setItem(
        'tundra.preferences.v1',
        JSON.stringify({ mode: 'tundra-clans', tundraSkin: scheme })
      );
    },
    { record, scheme }
  );
  await page.reload();
  await page.locator('#saved-area [data-do=resume]').click();
  await page.locator('#board').waitFor();
}
const waitFamily = (page, family, count) =>
  page.waitForFunction(
    ({ family, count }) => {
      const frames = window.plateFrames,
        last = frames[frames.length - 1];
      return last?.counts[family] === count && Object.keys(last.counts).length === 1;
    },
    { family, count }
  );
const snapshot = (page) => page.evaluate(() => localStorage.getItem('tundra.local.v1'));
async function change(page, family) {
  await page.locator('[data-do=game-menu]').click();
  await page.locator('#panel [data-do=settings]').click();
  await page.locator('input[name=pref-look][value="' + family + '"]').check();
  await page.locator('#panel .panel-heading [data-do=close]').click();
}
const mixed = (page) =>
  page.evaluate(() => window.plateFrames.filter((f) => Object.keys(f.counts).length > 1).length);

// Hold real full-size responses. The whole 97-tile field must immediately share
// one family, including when a new overview is held after an explicit switch.
// No paused request may submit an action, displace focused HUD controls or republish a stale look.
test('a late match switches as one family and stays playable through delayed detail', async (t) => {
  const { page, base } = await fixture(t);
  const oldDetails = Promise.withResolvers(),
    newSheet = Promise.withResolvers(),
    newDetails = Promise.withResolvers();
  await page.route('**/atelier/aurora/*.svg', async (r) => {
    await oldDetails.promise;
    await r.continue().catch(() => {});
  });
  await page.route('**/atelier-previews/ochre.webp', async (r) => {
    await newSheet.promise;
    await r.continue().catch(() => {});
  });
  await page.route('**/atelier/ochre/REG_RIVER_CURVE_NW_DEER_02.svg', async (r) => {
    await newDetails.promise;
    await r.continue().catch(() => {});
  });
  try {
    await open(page, base, finalTurn, 'aurora');
    await page.locator('[data-do=fit]').click();
    await waitFamily(page, 'aurora', 97);
    await page.waitForFunction(() =>
      window.plateFrames.some((f) => f.preview === 97 && f.figures === 18 && f.camps === 4)
    );
    const hud = page.locator('#turn-panel [data-action="fisher:0"]');
    await hud.focus();
    await page.evaluate(() => {
      window.originalFocus = document.activeElement;
      window.hudWrites = 0;
      new MutationObserver((e) => (window.hudWrites += e.length)).observe(
        document.querySelector('#turn-panel'),
        { childList: true }
      );
    });
    oldDetails.resolve();
    await page.waitForFunction(() => window.plateFrames.some((f) => f.detail === 97));
    assert.deepEqual(
      await page.evaluate(() => [
        window.hudWrites,
        document.activeElement === window.originalFocus
      ]),
      [0, true]
    );
    assert.equal(await snapshot(page), finalTurn);
    await change(page, 'ochre');
    await page.waitForFunction(
      () => [...window.decodedPlates].filter((url) => url.includes('/atelier/ochre/')).length >= 5
    );
    await waitFamily(page, 'aurora', 97);
    newSheet.resolve();
    await waitFamily(page, 'ochre', 97);
    assert.equal(await mixed(page), 0);
    await page.locator('[data-do=show-active]').click();
    const fisher = page.locator('.role-spots').getByRole('button', { name: 'Fisher', exact: true });
    await fisher.press('Enter');
    assert.equal(await snapshot(page), finalTurn);
    await page.locator('#turn-panel [data-action=pass]').press('Enter');
    await page.locator('.tile-tools [data-do=confirm]').press('Enter');
    const end = JSON.parse(await snapshot(page)),
      before = JSON.parse(finalTurn);
    assert.deepEqual(end.moves, [...before.moves, { type: 'action', id: 'pass' }]);
    assert.deepEqual(
      await page
        .locator('.standings tbody tr')
        .evaluateAll((rows) => rows.map((r) => Array.from(r.cells, (x) => x.textContent.trim()))),
      [
        ['1', 'Ash', '119'],
        ['2', 'Alder', '102'],
        ['3', 'Birch', '55'],
        ['4', 'Cedar', '51'],
        ['5', 'Elm', '50']
      ]
    );
    newDetails.resolve();
    await page.locator('[data-do=fit]').click();
    await waitFamily(page, 'ochre', 97);
    assert.equal(await mixed(page), 0);
  } finally {
    oldDetails.resolve();
    newSheet.resolve();
    newDetails.resolve();
  }
});

// A missing overview is not a missing tile: an entire visible set can still upgrade
// together from full sources. A genuinely missing individual plate keeps the existing
// fallback for precisely that one tile; a working overview must not conceal the error.
test('a failed seasonal resource falls back at the correct level', async (t) => {
  const { page, base } = await fixture(t);
  await page.route('**/atelier-previews/aurora.webp', (r) => r.fulfill({ status: 404, body: '' }));
  const chosen = 'REG_RIVER_CURVE_NW_DEER_02';
  await page.route('**/atelier/ochre/' + chosen + '.svg', (r) =>
    r.fulfill({ status: 404, body: '' })
  );
  await open(page, base, finalTurn, 'aurora');
  await page.locator('[data-do=fit]').click();
  await waitFamily(page, 'aurora', 97);
  assert.ok(await page.evaluate(() => window.plateFrames.some((f) => f.detail === 97)));
  assert.equal(await mixed(page), 0);
  await change(page, 'ochre');
  await page.waitForFunction(() =>
    window.plateFrames.some((f) => f.counts.ochre === 96 && f.counts.other === 1)
  );
  assert.equal(await snapshot(page), finalTurn);
  await page.locator('[data-do=show-active]').click();
  await page.locator('.tile-tools [data-do=pass-here]').press('Enter');
  assert.equal(JSON.parse(await snapshot(page)).moves.length, 192);
});

// Even while its genuine high-resolution response is held, the hand depicts its own
// tile in the selected family. A late prior-family response cannot take it over.
test('the current hand refines to the selected vector without requesting the following hand', async (t) => {
  const { page, base } = await fixture(t),
    dist = process.env.TUNDRA_TEST_DIST;
  const tiles = JSON.parse(await fs.readFile(path.join(dist, 'data/tiles.json'), 'utf8'));
  const game = createGame({ mode: 'tundra-clans', tiles, seed: 78, players: ['Birch', 'Cedar'] });
  const record = JSON.stringify({ ...exportGame(game), deck: 'new-horizons' });
  const delayed = Promise.withResolvers(),
    pending = Promise.withResolvers(),
    requests = [];
  page.on('request', (req) => {
    const url = new URL(req.url()).pathname;
    if (url.startsWith('/atelier/snow/') || url.startsWith('/atelier/ochre/')) requests.push(url);
  });
  await page.route('**/atelier/snow/' + game.hand + '.svg', async (r) => {
    pending.resolve();
    await delayed.promise;
    await r.continue().catch(() => {});
  });
  try {
    await open(page, base, record, 'snow');
    await pending.promise;
    await page.waitForFunction(() => window.heldFamily === '/atelier-previews/snow.webp');
    const index = tiles.tiles
      .map((t) => t.id)
      .sort()
      .indexOf(game.hand);
    assert.deepEqual(await page.evaluate(() => window.handCell), [
      (index % 10) * 48,
      Math.floor(index / 10) * 48,
      48,
      48
    ]);
    await waitFamily(page, 'snow', 1);
    await page.locator('#board').press('ArrowRight');
    const rotate = page.locator('.tile-tools [data-do=rotate]');
    await rotate.press('Enter');
    assert.equal(await snapshot(page), record);
    await change(page, 'ochre');
    await page.waitForFunction(
      (id) =>
        window.heldFamily === '/atelier/ochre/' + id + '.svg' &&
        window.heldPixels >=
          Math.min(320, document.querySelector('#hand').clientWidth * devicePixelRatio),
      game.hand
    );
    delayed.resolve();
    await page.waitForFunction(
      (id) => window.decodedPlates.has('/atelier/snow/' + id + '.svg'),
      game.hand
    );
    assert.ok(
      await page.evaluate((id) => window.heldFamily === '/atelier/ochre/' + id + '.svg', game.hand)
    );
    assert.deepEqual(
      new Set(requests.map((url) => url.split('/').pop())),
      new Set([
        'START_01.svg',
        game.hand + '.svg',
        'REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01.svg'
      ])
    );
    assert.equal(await snapshot(page), record);
  } finally {
    delayed.resolve();
  }
});
