import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium, firefox, webkit } from 'playwright';
import { createGame, exportGame, legalPlacements } from '../engine/index.js';
import { createRoomServer } from './server.mjs';
import { decodePaintedClues } from '../visuals/painted-clues.js';

const dist = process.env.TUNDRA_TEST_DIST;
const native = await fs.readFile(
  new URL('../../HunterGatherers-iOS/App/Assets/painted-clues.json', import.meta.url)
);
const oracle = JSON.parse(native).families;

// The installed asset must be the same physical geometry Apple and Android package.
// Unknown versions and malformed tile data must not supply a misleading rectangle.
test('the offline build preserves the canonical painted envelopes and rejects stale geometry', async () => {
  assert.deepEqual(await fs.readFile(path.join(dist, 'data/painted-clues.json')), native);
  assert.equal(decodePaintedClues({ version: 2, families: oracle }), undefined);
  const family = decodePaintedClues({
    version: 1,
    families: {
      ink: {
        one: [[32, 64, 96, 128]],
        empty: [],
        wrong: [[0, 1, 300, 30]],
        mixed: [
          [0, 8, 7, 9],
          [5, 4, 0, 9]
        ]
      }
    }
  }).get('ink');
  assert.equal(family.has('wrong'), false);
  assert.equal(family.has('mixed'), false);
  assert.deepEqual(family.get('empty'), [[], [], [], []]);
  // This off-center box must turn about the center of the actual inset painting.
  const unturned = family.get('one')[0][0],
    turned = family.get('one')[1][0];
  assert.ok(Math.abs(unturned.x - (0.008 + 0.984 / 4)) < 1e-10);
  assert.ok(Math.abs(unturned.y - (0.008 + (0.984 * 3) / 8)) < 1e-10);
  assert.ok(
    Math.abs(turned.x - (1 - unturned.y)) < 1e-10 && Math.abs(turned.y - unturned.x) < 1e-10
  );
  assert.equal(turned.halfHeight, unturned.halfWidth);
});

async function site(t) {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-archive-ink-'));
  const server = createRoomServer({ dist, dataDir });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    await fs.rm(dataDir, { recursive: true, force: true });
  });
  const browser = await { chromium, firefox, webkit }[
    process.env.TUNDRA_BROWSER || 'chromium'
  ].launch();
  t.after(() => browser.close());
  return { browser, base: 'http://127.0.0.1:' + server.address().port + '/' };
}

// Measure the real map and settled token transforms, including a tilted board. Waiting
// for the decoded surface to be drawn avoids qualifying a temporary fallback image.
function observeDrawing() {
  const proto = CanvasRenderingContext2D.prototype,
    fill = proto.fillRect,
    arc = proto.arc,
    draw = proto.drawImage;
  const copies = new WeakMap();
  window.drawnSources = new Set();
  proto.fillRect = function (x, y, w, h) {
    if (this.canvas.id === 'board' && w === 0.98 && (h === 0.98 || h === 1.06))
      window.drawnMap = this.getTransform().toJSON();
    return fill.apply(this, arguments);
  };
  proto.arc = function (x, y, r) {
    if (this.canvas.id === 'board' && x === 0 && y === 0 && r === 0.165)
      window.drawnFigure = this.getTransform().toJSON();
    return arc.apply(this, arguments);
  };
  proto.drawImage = function (image) {
    const src = image.currentSrc || image.src || copies.get(image);
    if (src) {
      copies.set(this.canvas, src);
      if (this.canvas.id === 'board') window.drawnSources.add(src);
    }
    return draw.apply(this, arguments);
  };
}

async function start(page, base, entry) {
  const { seed, mode, deck, skin, tilt, x, y, rotation } = entry;
  const tiles = JSON.parse(
    await fs.readFile(
      path.join(dist, 'data', deck === 'ancient-trails' ? 'tile_db.json' : 'tiles.json')
    )
  );
  const state = createGame({ mode, tiles, seed, players: ['Cedar', 'Ember'] });
  assert.ok(legalPlacements(state).some((p) => p.x === x && p.y === y && p.rotation === rotation));
  await page.addInitScript(observeDrawing);
  await page.goto(base);
  await page.evaluate(
    ({ record, prefs }) => {
      localStorage.setItem('tundra.local.v1', JSON.stringify(record));
      localStorage.setItem('tundra.preferences.v1', JSON.stringify(prefs));
    },
    {
      record: { ...exportGame(state), deck },
      prefs: { language: 'en', mode, skin, earlySkin: skin, tilt }
    }
  );
  await page.reload();
  await page.locator('#saved-area [data-do=resume]').click();
  await page.waitForFunction(() => window.drawnMap?.a > 0);
  const point = await page.evaluate(
    ({ x, y }) => {
      const b = document.querySelector('#board').getBoundingClientRect(),
        m = window.drawnMap;
      return [b.x + m.e + (x + 0.5) * m.a, b.y + m.f + (y + 0.5) * m.d];
    },
    { x, y }
  );
  await page.mouse.click(...point);
  const confirm = page.locator('.tile-tools [data-do=confirm]');
  for (let turn = 0; turn < rotation; turn++)
    await page.locator('.tile-tools [data-do=rotate]').click();
  await confirm.click();
  const suffix =
    '/classic/' +
    skin +
    '/' +
    state.hand +
    (skin === 'woodcut' || skin === 'first-light' ? '.png' : '.svg');
  await page.waitForFunction(
    (end) => [...window.drawnSources].some((src) => src.endsWith(end)),
    suffix
  );
  await page.locator('.role-token:visible').first().waitFor();
  return { id: state.hand, confirm };
}

// Sample inside the independently authored rectangles at source-grid resolution.
// The test transforms each source point, not the application’s rotated rectangle.
async function overlap(page, entry, id, settled) {
  const boxes = oracle[entry.family][id];
  assert.ok(boxes?.length);
  return page.evaluate(
    async ({ x, y, rotation, boxes, settled }) => {
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      const m = window.drawnMap,
        board = document.querySelector('#board').getBoundingClientRect(),
        figure = window.drawnFigure;
      const discs = settled
        ? [
            {
              x: figure.e,
              y: figure.f,
              rx: Math.abs(figure.a) * 0.165,
              ry: Math.abs(figure.d) * 0.165
            }
          ]
        : [...document.querySelectorAll('.role-token:not([hidden])')].map((b) => {
            const r = b.getBoundingClientRect();
            return {
              x: r.x - board.x + r.width / 2,
              y: r.y - board.y + r.height / 2,
              rx: r.width / 2,
              ry: r.height / 2
            };
          });
      let covered = 0,
        probed = 0;
      for (const [x0, y0, x1, y1] of boxes)
        for (let j = y0; j < y1; j++)
          for (let i = x0; i < x1; i++) {
            let u = (i + 0.5) / 256,
              v = (j + 0.5) / 256;
            for (let n = 0; n < rotation; n++) [u, v] = [1 - v, u];
            const px = m.e + (x + 0.008 + 0.984 * u) * m.a,
              py = m.f + (y + 0.008 + 0.984 * v) * m.d;
            probed++;
            if (discs.some((d) => ((px - d.x) / d.rx) ** 2 + ((py - d.y) / d.ry) ** 2 < 1))
              covered++;
          }
      return {
        covered,
        probed,
        count: discs.length,
        minWidth: Math.min(...discs.map((d) => d.rx * 2))
      };
    },
    { ...entry, boxes, settled }
  );
}
const oldRiver = {
  seed: 8,
  mode: 'hg-classic',
  deck: 'new-horizons',
  skin: 'woodcut',
  family: 'ink',
  tilt: false,
  x: 0,
  y: 1,
  rotation: 1,
  choice: 'fisher:0',
  width: 384,
  height: 800
};

async function pick(page, entry, confirm) {
  const [role, connection] = entry.choice.split(':');
  const site = page.locator('[data-spot="' + entry.x + ',' + entry.y + '/' + connection + '"]');
  await site.press('Enter');
  const picker = page.locator('.site-picker:visible');
  if (await picker.count())
    await picker.locator('[data-role-choice="' + entry.choice + '"]').press('Enter');
  const moves = () =>
    page.evaluate(() => JSON.parse(localStorage.getItem('tundra.local.v1')).moves);
  assert.equal((await moves()).length, 1);
  await confirm.press('Enter');
  await page.waitForFunction(() => !!window.drawnFigure);
  assert.equal((await moves())[1].id, entry.choice, role);
}

// Seeds 8 and 150 previously covered the fish and deer in the owner's original
// Woodcut. Exercise the other vector editions and a distinct 95-tile painting as well.
test('archived ink remains visible around the original legal site before and after commitment', async (t) => {
  const { browser, base } = await site(t);
  for (const entry of [
    oldRiver,
    { ...oldRiver, seed: 150, x: 1, y: 0, width: 320, height: 640, choice: 'hunter:2' },
    { ...oldRiver, skin: 'living-ink', tilt: true, width: 1280 },
    {
      ...oldRiver,
      seed: 150,
      x: 1,
      y: 0,
      skin: 'scout-marks',
      family: 'scout',
      tilt: true,
      width: 844,
      height: 390,
      choice: 'hunter:2'
    },
    {
      ...oldRiver,
      seed: 13,
      deck: 'ancient-trails',
      skin: 'first-light',
      family: 'dawn',
      x: 0,
      y: -1,
      choice: 'hunter:1'
    }
  ]) {
    const ctx = await browser.newContext({
      viewport: { width: entry.width, height: entry.height },
      locale: 'en',
      reducedMotion: 'reduce'
    });
    try {
      const page = await ctx.newPage(),
        { id, confirm } = await start(page, base, entry);
      const before = await overlap(page, entry, id, false);
      assert.ok(before.probed > 100 && before.count >= 2 && before.minWidth >= 44, entry.skin);
      assert.equal(before.covered, 0, entry.skin + ' active discs cover source ink on ' + id);
      await pick(page, entry, confirm);
      const after = await overlap(page, entry, id, true);
      assert.ok(after.probed > 100 && after.count === 1 && after.minWidth > 8);
      assert.equal(after.covered, 0, entry.skin + ' settled figure covers source ink on ' + id);
    } finally {
      await ctx.close();
    }
  }
});

// An obsolete resource cannot authorize a different action or damage the record.
// A late good resource redraws the current board without replaying or committing a move.
test('an unavailable, stale or delayed visual atlas preserves play and the saved record', async (t) => {
  const { browser, base } = await site(t);
  for (const fault of ['unavailable', 'stale', 'delayed']) {
    const ctx = await browser.newContext({
      viewport: { width: 384, height: 800 },
      serviceWorkers: 'block'
    });
    const requests = [];
    try {
      const page = await ctx.newPage();
      await page.route('**/data/painted-clues.json', async (route) => {
        if (fault === 'unavailable') return route.abort('failed');
        if (fault === 'stale') return route.fulfill({ json: { version: 2, families: oracle } });
        requests.push(route);
      });
      const { id, confirm } = await start(page, base, oldRiver),
        raw = await page.evaluate(() => localStorage.getItem('tundra.local.v1'));
      const before = await overlap(page, oldRiver, id, false);
      assert.ok(before.covered > 0, 'The known anchor-only control must be observable');
      if (fault === 'delayed') {
        for (const r of requests)
          await r.fulfill({ body: native, contentType: 'application/json' }).catch(() => {});
        await page.waitForFunction(() =>
          performance
            .getEntriesByType('resource')
            .some((r) => r.name.endsWith('/data/painted-clues.json'))
        );
        assert.equal((await overlap(page, oldRiver, id, false)).covered, 0);
        assert.equal(await page.evaluate(() => localStorage.getItem('tundra.local.v1')), raw);
      }
      await pick(page, oldRiver, confirm);
    } finally {
      await ctx.close();
    }
  }
});
