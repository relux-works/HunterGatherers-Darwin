import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium } from 'playwright';
import { createRoomServer } from './server.mjs';

async function fixture(t) {
  const dist = process.env.TUNDRA_TEST_DIST;
  assert.ok(dist);
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-northern-'));
  const server = createRoomServer({ dist, dataDir: root });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    await fs.rm(root, { recursive: true, force: true });
  });
  const browser = await chromium.launch();
  t.after(() => browser.close());
  const context = await browser.newContext({ serviceWorkers: 'block' }),
    page = await context.newPage();
  return { page, base: 'http://127.0.0.1:' + server.address().port + '/' };
}

// Real shipped atlas cells, including all rotations, must correspond to the same enlarged
// painting. A cache spanning the full 97 at peak detail must retain the newest and evict the oldest.
test(
  'all 97 northern overview squares stay aligned through the physical detail threshold',
  { timeout: 90000 },
  async (t) => {
    const { page, base } = await fixture(t);
    await page.goto(base);
    await page.waitForLoadState('networkidle');
    const result = await page.evaluate(async () => {
      const { northernTile } = await import('./visuals/tile-images.js');
      const { tileArtwork, northernPreview, drawRotated } = await import('./visuals/art.js');
      const { tiles } = await (await fetch('./data/tiles.json')).json();
      const surface = (def, px, cb) => northernTile(def, px, cb, northernPreview, tileArtwork);
      const bytes = (img, angle) => {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 108;
        const c = canvas.getContext('2d', { willReadFrequently: true });
        drawRotated(c, img, 0, 0, 108, angle);
        return c.getImageData(0, 0, 108, 108).data;
      };
      const error = (a, b) => {
        let n = 0;
        for (let i = 0; i < a.length; i += 4)
          n +=
            Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]);
        return n / (a.length * 0.75);
      };
      let maximum = 0,
        wrongRotation = 0;
      for (const tile of tiles) {
        const low = surface(tile, 144, () => {});
        if (low.side !== 108) throw Error('Missing prepared overview ' + tile.id);
        const large = await new Promise((resolve) => {
          const get = () => surface(tile, 432, () => resolve(get()));
          const current = get();
          if (current.width === 432) resolve(current);
        });
        if (large.width !== 432) throw Error('Missing detailed northern painting ' + tile.id);
        for (let i = 0; i < 4; i++)
          maximum = Math.max(maximum, error(bytes(low, i), bytes(large, i)));
        if (tile.id === 'START_01') wrongRotation = error(bytes(low, 0), bytes(large, 1));
      }
      const newest = surface(tiles.at(-1), 432, () => {}),
        oldest = surface(tiles[0], 432, () => {});
      return {
        count: tiles.length,
        maximum,
        wrongRotation,
        newest: newest.width,
        evicted: oldest.side,
        firstReturned: surface(tiles[0], 143, () => {}).side
      };
    });
    assert.equal(result.count, 97);
    assert.ok(result.maximum < 5, JSON.stringify(result));
    assert.ok(result.wrongRotation > result.maximum * 2, JSON.stringify(result));
    assert.equal(result.newest, 432);
    assert.equal(result.evicted, 108);
    assert.equal(result.firstReturned, 108);
  }
);

// An unavailable optional preview or enlarged PNG uses the genuine former painting. Real moves
// remain available; the failed artwork request never edits the saved match.
test(
  'original northern drawings recover an actual game when optional art resources are missing',
  { timeout: 45000 },
  async (t) => {
    const { page, base } = await fixture(t);
    await page.route('**/northern-preview.png', (route) => route.abort('failed'));
    await page.route('**/northern/*.png', (route) => route.abort('failed'));
    await page.goto(base);
    await page.waitForLoadState('networkidle');
    const result = await page.evaluate(async () => {
      const { northernTile } = await import('./visuals/tile-images.js'),
        { tileArtwork, northernPreview } = await import('./visuals/art.js');
      const { tiles } = await (await fetch('./data/tiles.json')).json(),
        def = tiles.find((t) => t.id === 'START_01');
      const read = (px, cb) => northernTile(def, px, cb, northernPreview, tileArtwork);
      const small = read(143, () => {}) === tileArtwork(def, 143);
      const inFlight = await new Promise((resolve) => {
        read(432, () => resolve(read(432, () => {})));
      });
      return { small, archived: inFlight === tileArtwork(def, 144) };
    });
    assert.deepEqual(result, { small: true, archived: true });
    await page.locator('#home-screen [data-do=setup]').click();
    await page.locator('#setup-form button[type=submit]').click();
    await page.locator('#board').waitFor();
    const before = await page.evaluate(() => localStorage.getItem('tundra.local.v1'));
    await page.locator('#board').press('ArrowRight');
    const confirm = page.locator('.tile-tools [data-do=confirm]');
    await confirm.waitFor();
    for (let i = 0; i < 4 && !(await confirm.isEnabled()); i++)
      await page.locator('.tile-tools [data-do=rotate]').click();
    assert.equal(await confirm.isEnabled(), true);
    assert.equal(await page.evaluate(() => localStorage.getItem('tundra.local.v1')), before);
    await confirm.click();
    assert.equal(
      await page.evaluate(() => JSON.parse(localStorage.getItem('tundra.local.v1')).moves.length),
      1
    );
  }
);
