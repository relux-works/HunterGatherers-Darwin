import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium } from 'playwright';
import { createRoomServer } from './server.mjs';
import { paint, terrainMask } from '../../.scripts/assets/first-light/paint.mjs';

const dist = process.env.TUNDRA_TEST_DIST;
const catalog = JSON.parse(
  await fs.readFile(new URL('../../Specs/tile_db.json', import.meta.url))
).tiles;
const anchors = JSON.parse(
  await fs.readFile(new URL('../../Specs/first_light_anchors.json', import.meta.url))
).tiles;

async function openSite(t) {
  assert.ok(dist, 'Set TUNDRA_TEST_DIST to the built website');
  const data = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-first-light-'));
  const server = createRoomServer({ dist, dataDir: data });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    await fs.rm(data, { recursive: true, force: true });
  });
  const browser = await chromium.launch();
  t.after(() => browser.close());
  const context = await browser.newContext({ locale: 'ru-RU', serviceWorkers: 'block' });
  const page = await context.newPage(),
    base = 'http://127.0.0.1:' + server.address().port + '/';
  await page.goto(base);
  await page.locator('#home-screen [data-do=setup]').waitFor();
  return { page, context, base };
}

// Read actual 384px shipped artwork at the edges. A 95-catalog square may own two
// feature types on one side, so measure terrain near both flanking lanes on grass and forest.
test(
  'painted edge colors, every encoded asset and every visual feature belong to their original tile',
  { timeout: 100000 },
  async (t) => {
    const { page } = await openSite(t);
    for (const tile of catalog) {
      const sample = await page.evaluate(
        async ({ id, mask }) => {
          async function pixels(url, size) {
            const image = new Image();
            image.src = url;
            await image.decode();
            const canvas = document.createElement('canvas');
            canvas.width = canvas.height = size;
            const c = canvas.getContext('2d', { willReadFrequently: true });
            c.drawImage(image, 0, 0, size, size);
            return c.getImageData(0, 0, size, size).data;
          }
          const paints = await pixels('./classic/first-light/' + id + '.png', 100);
          const url = URL.createObjectURL(new Blob([mask], { type: 'image/svg+xml' }));
          let owners;
          try {
            owners = await pixels(url, 100);
          } finally {
            URL.revokeObjectURL(url);
          }
          const rgba = (arr, x, y) => arr.subarray((y * 100 + x) * 4, (y * 100 + x) * 4 + 3);
          const edges = [];
          for (let side = 0; side < 4; side++) {
            const readings = [];
            for (const lane of [25, 50, 75]) {
              let red = 0,
                green = 0,
                blue = 0;
              for (let offset = -2; offset <= 2; offset++)
                for (let depth = 1; depth <= 3; depth++) {
                  let x = lane + offset,
                    y = depth;
                  for (let i = 0; i < side; i++) [x, y] = [99 - y, x];
                  const color = rgba(paints, x, y);
                  red += color[0];
                  green += color[1];
                  blue += color[2];
                }
              readings.push(
                blue > green * 0.89 && blue > red * 1.05
                  ? 'RIVER'
                  : green > red * 1.015
                    ? 'FOREST'
                    : 'GRASS'
              );
            }
            edges.push(
              readings[1] === 'RIVER'
                ? 'RIVER'
                : readings[0] === 'FOREST' && readings[2] === 'FOREST'
                  ? 'FOREST'
                  : 'GRASS'
            );
          }
          return {
            edges,
            mask: Array.from({ length: 10000 }, (_, i) => Math.round(owners[4 * i] / 20))
          };
        },
        { id: tile.id, mask: terrainMask(tile) }
      );
      assert.deepEqual(
        sample.edges,
        ['N', 'E', 'S', 'W'].map((d) => tile.edges[d]),
        tile.id
      );
      const art = paint(tile, sample.mask);
      assert.deepEqual(art.anchors, anchors[tile.id], tile.id);
      const counts = await page.evaluate((svg) => {
        const xml = new DOMParser().parseFromString(svg, 'image/svg+xml');
        return [...xml.querySelectorAll('[data-feature]')].map((f) =>
          [...f.querySelectorAll('[data-glyph]')].map((m) => m.getAttribute('data-glyph')).sort()
        );
      }, art.svg);
      for (const [i, c] of tile.connections.entries()) {
        const a = c.assets;
        assert.deepEqual(
          counts[i],
          [
            ...a.animals,
            ...Array(a.fish).fill('FISH'),
            ...Array(a.mushrooms).fill('MUSHROOM'),
            ...(a.menhir ? ['STONE'] : [])
          ].sort(),
          tile.id + '/' + c.id
        );
        const p = art.anchors[c.id],
          owner = sample.mask[Math.round(p.y * 100) * 100 + Math.round(p.x * 100)];
        assert.equal(owner, c.type === 'GRASSLAND' ? 0 : c.id + 1, tile.id + '/' + c.id);
      }
      const last = tile.special === 'NONE' ? 0 : 1;
      assert.equal(
        (art.svg.match(new RegExp('data-glyph="' + tile.special + '"', 'g')) || []).length,
        last,
        tile.id
      );
    }
  }
);

// An existing record loads its own deck, rotates the same real rules, and switches artwork
// without writing a move. A preference on either deck survives use of the other deck.
test(
  'restoring and switching the two artwork editions preserves the local game and its other preferences',
  { timeout: 70000 },
  async (t) => {
    const { page } = await openSite(t);
    async function restore(deck, oldPreferences) {
      await page.evaluate(
        async ({ deck, oldPreferences }) => {
          const { createGame, exportGame } = await import('./engine/index.js');
          const tiles = await (
            await fetch('./data/' + (deck === 'ancient-trails' ? 'tile_db' : 'tiles') + '.json')
          ).json();
          const record = exportGame(
            createGame({ mode: 'hg-classic', tiles, seed: 6, players: ['Birch', 'Cedar'] })
          );
          localStorage.setItem('tundra.local.v1', JSON.stringify({ ...record, deck }));
          const old = JSON.parse(localStorage.getItem('tundra.preferences.v1') || '{}');
          localStorage.setItem(
            'tundra.preferences.v1',
            JSON.stringify({ ...old, mode: 'hg-classic', classicDeck: deck, ...oldPreferences })
          );
        },
        { deck, oldPreferences }
      );
      await page.reload();
      await page.locator('[data-do=resume]').click();
      await page.locator('#board').waitFor();
    }
    async function settings() {
      await page.locator('[data-do=game-menu]').click();
      await page.locator('dialog [data-do=settings]').click();
      return page.locator('#panel');
    }
    const done = () => page.locator('dialog [data-do=close]').last().click();
    const record = () => page.evaluate(() => localStorage.getItem('tundra.local.v1'));
    const hand = () => page.locator('#hand').evaluate((c) => c.toDataURL());
    await restore('ancient-trails', { skin: 'living-ink' });
    await page.waitForLoadState('networkidle');
    assert.match(
      await page.evaluate(() =>
        performance
          .getEntriesByType('resource')
          .map((e) => e.name)
          .join(' ')
      ),
      /classic\/first-light\//
    );
    const original = await record(),
      painted = await hand();
    const early = (await settings()).locator('#pref-skin');
    assert.equal(await early.inputValue(), 'first-light');
    assert.deepEqual(await early.locator('option').allTextContents(), ['Первый свет', 'Карта троп']);
    await early.selectOption('trail-map');
    await done();
    const diagram = await hand();
    assert.notEqual(diagram, painted);
    assert.equal(await record(), original);
    await restore('new-horizons');
    const modern = await settings();
    assert.equal(await modern.locator('[name=pref-look]:checked').inputValue(), 'living-ink');
    assert.equal(await modern.locator('[name=pref-look][value=first-light]').count(), 0);
    await modern.locator('[name=pref-look][value=scout-marks]').check();
    await done();
    await restore('ancient-trails');
    const restored = (await settings()).locator('#pref-skin');
    assert.equal(await restored.inputValue(), 'trail-map');
    await restored.selectOption('first-light');
    await done();
    await page.waitForLoadState('networkidle');
    assert.equal(await hand(), painted);
    assert.equal(await record(), original);
    await restore('new-horizons');
    assert.equal(await (await settings()).locator('[name=pref-look]:checked').inputValue(), 'scout-marks');
    // A pre-0.2.2 explicitly selected ancient diagram remains selected without a new preference key.
    await restore('ancient-trails', { skin: 'trail-map', earlySkin: undefined });
    assert.equal(await (await settings()).locator('#pref-skin').inputValue(), 'trail-map');
    // A failed optional paint mapping must not trap a real historical record at startup.
    await page.route('**/data/first-light-anchors.json', (route) => route.abort('failed'));
    await restore('ancient-trails', { earlySkin: 'first-light' });
    await page.waitForLoadState('networkidle');
    assert.equal(await hand(), diagram);
    assert.equal(await record(), original);
    assert.equal(await page.locator('#board').isVisible(), true);
    // A held optional response may arrive after the saved board has become interactive.
    // The fallback renders immediately, then the painted hand replaces it on the same record.
    await page.unroute('**/data/first-light-anchors.json');
    let receive;
    const pending = new Promise(resolve => { receive = resolve; });
    await page.route('**/data/first-light-anchors.json', route => receive(route));
    page.setDefaultTimeout(5000);
    await restore('ancient-trails', { earlySkin: 'first-light' });
    assert.equal(await hand(), diagram);
    await page.locator('[data-do=step]').click();
    const staged = page.locator('.tile-tools');
    const before = await staged.getAttribute('aria-label');
    const route = await pending;
    await route.fulfill({ contentType: 'application/json', body: JSON.stringify({version: 1, tiles: anchors}) });
    await page.waitForFunction(expected => document.querySelector('#hand').toDataURL() === expected, painted);
    assert.equal(await staged.getAttribute('aria-label'), before);
    assert.equal(await record(), original);
  }
);
