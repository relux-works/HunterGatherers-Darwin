import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium } from 'playwright';
import { createRoomServer } from './server.mjs';

const dist = process.env.TUNDRA_TEST_DIST;
const screenshotDir = process.env.TUNDRA_PLACEMENT_WINDOWS;
async function saveWindow(page, name) {
  if (!screenshotDir) return;
  await fs.mkdir(screenshotDir, { recursive: true });
  await page.locator('#game-screen').screenshot({ path: path.join(screenshotDir, name + '.png') });
}
async function configure(page, base, mode, deck, seed, tilt = false, moves = []) {
  await page.goto(base);
  await page.locator('#home-screen [data-do=setup]').waitFor();
  await page.evaluate(
    async ({ mode, deck, seed, tilt, moves }) => {
      const { createGame, exportGame, applyMove } = await import('./engine/index.js');
      const doc = await (
        await fetch(deck === 'ancient-trails' ? './data/tile_db.json' : './data/tiles.json')
      ).json();
      let game = createGame({ mode, tiles: doc, seed, players: ['Cedar', 'Ember'] });
      for (const move of moves) game = applyMove(game, move);
      localStorage.setItem('tundra.local.v1', JSON.stringify({ ...exportGame(game), deck }));
      localStorage.setItem('tundra.preferences.v1', JSON.stringify({ mode, tilt }));
    },
    { mode, deck, seed, tilt, moves }
  );
  await page.reload();
  await page.locator('[data-do=resume]').click();
  await page.locator('#board').waitFor();
}
const record = (page) => page.evaluate(() => JSON.parse(localStorage.getItem('tundra.local.v1')));
const center = (b) => ({ x: b.x + b.width / 2, y: b.y + b.height / 2 });
async function mapPoint(page, x, y, tilt) {
  const b = await page.locator('#board').boundingBox();
  const t = tilt ? 0.79 : 1;
  const scale = Math.max(16, Math.min(116, (b.width - 34) / 3.6, (b.height - 54) / (3.6 * t)));
  const c = center(b);
  return { x: c.x + x * scale, y: c.y + y * scale * t };
}
async function drag(page, from, to, touch = false, cancel = false) {
  if (touch) {
    const cdp = await page.context().newCDPSession(page);
    const fire = (type, x, y) =>
      cdp.send('Input.dispatchTouchEvent', {
        type,
        touchPoints: x === undefined ? [] : [{ x, y, id: 1 }]
      });
    try {
      await fire('touchStart', from.x, from.y);
      for (let i = 1; i <= 12; i++)
        await fire(
          'touchMove',
          from.x + ((to.x - from.x) * i) / 12,
          from.y + ((to.y - from.y) * i) / 12
        );
      await fire(cancel ? 'touchCancel' : 'touchEnd');
    } finally {
      await cdp.detach();
    }
  } else {
    await page.mouse.move(from.x, from.y);
    await page.mouse.down();
    await page.mouse.move(to.x, to.y, { steps: 12 });
    if (cancel) await page.keyboard.press('Escape');
    await page.mouse.up();
  }
}
const tools = (page) => page.locator('.tile-tools');
const tool = (page, cmd) => tools(page).locator('[data-do="' + cmd + '"]');
const pressed = async (locator) => assert.equal(await locator.isEnabled(), true);

// Tests use real authored catalogues and the production v1 replay format. Each directional
// witness is chosen independently from physical edge matches, not inferred from the UI.
test(
  'genuine hand and map drags preserve angles, reject mismatches, and commit only at the tile',
  { timeout: 140000 },
  async () => {
    assert.ok(dist, 'Provide a generated website in TUNDRA_TEST_DIST');
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-pointer-'));
    const server = createRoomServer({ dist, dataDir: rooms, pollMs: 80 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const base = 'http://127.0.0.1:' + server.address().port + '/';
    let browser;
    try {
      browser = await chromium.launch();
      for (const [mode, deck, seed, touch, tilt] of [
        ['tundra-clans', 'new-horizons', 6, false, false],
        ['hg-classic', 'new-horizons', 6, true, true],
        ['hg-classic', 'ancient-trails', 6, false, false],
        ['tundra-clans', 'new-horizons', 0, false, false]
      ]) {
        const ctx = await browser.newContext({
          locale: touch ? 'ru-RU' : 'en-GB',
          hasTouch: touch,
          isMobile: touch,
          viewport: touch ? { width: 390, height: 844 } : { width: 1250, height: 840 }
        });
        try {
          const p = await ctx.newPage();
          p.setDefaultTimeout(9000);
          const errors = [];
          p.on('pageerror', (e) => errors.push(String(e)));
          await configure(p, base, mode, deck, seed, tilt);
          const hand = p.locator('[data-do=inspect-hand]');
          await hand.waitFor();
          assert.equal(await tools(p).isVisible(), false);
          const rotateHand = (cmd) => p.locator('.hand-rig [data-do="' + cmd + '"]').click();
          await rotateHand('rotate');
          await rotateHand('rotate-left');
          if (deck === 'ancient-trails') {
            await rotateHand('rotate');
            await rotateHand('rotate');
          }
          const east = await mapPoint(p, deck === 'ancient-trails' ? -1 : 1, 0, tilt);
          await drag(p, center(await hand.boundingBox()), east, touch);
          await tools(p).waitFor();
          assert.equal(await tool(p, 'confirm').isEnabled(), false);
          assert.equal((await record(p)).moves.length, 0);
          const before = await tools(p).boundingBox();
          const originalLabel = await tools(p).getAttribute('aria-label');
          const occupied = await mapPoint(p, 0, 0, tilt);
          await drag(p, east, occupied, touch);
          assert.equal(await tools(p).getAttribute('aria-label'), originalLabel);
          const other = await mapPoint(p, 0, -1, tilt);
          await drag(p, east, other, touch, true);
          assert.equal(await tools(p).getAttribute('aria-label'), originalLabel);
          assert.equal((await record(p)).moves.length, 0);
          if (seed === 0) {
            for (let i = 0; i < 4; i++) {
              await tool(p, 'rotate').click();
              assert.equal(await tool(p, 'confirm').isEnabled(), false);
            }
            // Pan away while the rejected draft stays at exactly the selected square.
            const b = await p.locator('#board').boundingBox();
            await p.mouse.move(b.x + 12, b.y + 48);
            await p.mouse.down();
            await p.mouse.move(b.x + b.width - 18, b.y + 48, { steps: 10 });
            await p.mouse.up();
            await p.locator('[data-do=show-active]').click();
            await tools(p).waitFor();
            assert.equal(await tools(p).getAttribute('aria-label'), originalLabel);
            assert.equal(await tool(p, 'confirm').isEnabled(), false);
            await tool(p, 'return-tile').click();
            assert.equal(await tools(p).isVisible(), false);
            assert.equal((await record(p)).moves.length, 0);
            continue;
          }
          await tool(p, deck === 'ancient-trails' ? 'rotate-left' : 'rotate').click();
          await pressed(tool(p, 'confirm'));
          const after = await tools(p).boundingBox();
          assert.deepEqual(
            [Math.round(after.x), Math.round(after.y)],
            [Math.round(before.x), Math.round(before.y)]
          );
          if (deck !== 'ancient-trails') {
            const south = await mapPoint(p, 0, 1, tilt);
            await drag(p, east, south, touch);
            assert.equal(await tool(p, 'confirm').isEnabled(), false);
            await tool(p, 'rotate-left').click();
            assert.equal(await tool(p, 'confirm').isEnabled(), false);
            await tool(p, 'rotate-left').click();
            await pressed(tool(p, 'confirm'));
            const spot = await tools(p).boundingBox();
            assert.ok(Math.hypot(center(spot).x - south.x, center(spot).y - south.y) < 190);
          }
          await saveWindow(p, touch ? 'touch-staged' : 'mouse-staged-' + deck);
          const stagedBar = await tools(p).boundingBox();
          await tool(p, 'confirm').click();
          await tool(p, 'pass-here').waitFor();
          const roleBar = await tools(p).boundingBox();
          assert.ok(
            Math.hypot(
              center(stagedBar).x - center(roleBar).x,
              center(stagedBar).y - center(roleBar).y
            ) < 55,
            'confirm and role/pass must stay close when the camera settles'
          );
          const committed = await record(p);
          assert.equal(committed.moves.length, 1);
          assert.deepEqual(
            committed.moves[0],
            deck === 'ancient-trails'
              ? { type: 'place', x: -1, y: 0, rotation: 1 }
              : { type: 'place', x: 0, y: 1, rotation: 3 }
          );
          await saveWindow(p, touch ? 'touch-follower' : 'mouse-follower-' + deck);
          await tool(p, 'pass-here').click();
          assert.equal((await record(p)).moves.length, 2);
          if (!touch && deck === 'new-horizons' && seed === 6) {
            // A real tap at the east cell keeps angle zero. Both keyboard directions
            // change only the draft; Enter commits the sole legal angle and keeps board focus.
            await configure(p, base, mode, deck, seed);
            const canvas = p.locator('#board');
            const tapped = await mapPoint(p, 1, 0, false);
            await p.mouse.click(tapped.x, tapped.y);
            await canvas.focus();
            await canvas.press('Shift+r');
            await canvas.press('Enter');
            assert.equal(await tool(p, 'confirm').isEnabled(), false);
            assert.equal((await record(p)).moves.length, 0);
            await canvas.press('r');
            assert.equal(await tool(p, 'confirm').isEnabled(), false);
            await canvas.press('r');
            assert.equal(await tool(p, 'confirm').isEnabled(), true);
            assert.equal(await canvas.evaluate((el) => el === document.activeElement), true);
            await canvas.press('Enter');
            assert.deepEqual((await record(p)).moves, [{ type: 'place', x: 1, y: 0, rotation: 1 }]);
            assert.equal(await canvas.evaluate((el) => el === document.activeElement), true);
          }
          assert.deepEqual(errors, []);
        } finally {
          await ctx.close();
        }
      }
    } finally {
      await browser?.close();
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
      await fs.rm(rooms, { recursive: true, force: true });
    }
  }
);

// A cold page may have a restored local link but never receive an online DOM event.
// Route changes should only resample navigator.onLine, without reloading or writing a game.
test(
  'offline indicator recovers from missing notification without a network probe or reload',
  { timeout: 30000 },
  async () => {
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-offline-indicator-'));
    const server = createRoomServer({ dist, dataDir: rooms, pollMs: 80 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const base = 'http://127.0.0.1:' + server.address().port + '/';
    let browser;
    try {
      browser = await chromium.launch();
      const context = await browser.newContext({ serviceWorkers: 'block' });
      await context.addInitScript(() => {
        window.testOnlineSignal = false;
        Object.defineProperty(navigator, 'onLine', {
          configurable: true,
          get: () => window.testOnlineSignal
        });
      });
      const page = await context.newPage();
      const errors = [];
      page.on('pageerror', (e) => errors.push(String(e)));
      await page.goto(base);
      await page.locator('#offline').waitFor();
      await page.locator('#home-screen [data-do=setup]').waitFor();
      await page.waitForLoadState('networkidle');
      let requests = 0;
      page.on('request', () => requests++);
      const simple = () => page.locator('#offline').waitFor({ state: 'hidden', timeout: 6000 });
      await page.evaluate(() => {
        window.testOnlineSignal = true;
        window.pageSentinel = Object.freeze({ ok: true });
      });
      await simple();
      await page.evaluate(() => {
        window.testOnlineSignal = false;
        window.dispatchEvent(new Event('offline'));
      });
      await page.locator('#offline').waitFor();
      await page.evaluate(() => {
        window.testOnlineSignal = true;
        window.dispatchEvent(new Event('pageshow'));
      });
      await simple();
      assert.equal(await page.evaluate(() => window.pageSentinel.ok), true);
      assert.equal(requests, 0);
      assert.deepEqual(errors, []);
      await page.locator('[data-do=settings]:visible').first().click();
      const status = page.locator('tundra-offline [role=status]');
      await status.waitFor();
      assert.match(await status.textContent(), /could not|unavailable/i);
      await page.keyboard.press('Escape');
      await page.locator('#home-screen [data-do=setup]').press('Enter');
      await page.locator('#setup-form button[type=submit]').press('Enter');
      await page.locator('#board').waitFor();
      await context.close();
    } finally {
      await browser?.close();
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
      await fs.rm(rooms, { recursive: true, force: true });
    }
  }
);

// Supported water/forest features remain distinct on small screens. Hover/focus and
// choosing a site do not score or spend a piece until the real adjacent confirm is used.
test(
  'crowded water sites, protected tiger artwork and landscape controls stay reachable',
  { timeout: 140000 },
  async () => {
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-sites-')),
      server = createRoomServer({ dist, dataDir: rooms, pollMs: 80 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const base = 'http://127.0.0.1:' + server.address().port + '/';
    let browser;
    try {
      browser = await chromium.launch();
      for (const [seed, move, viewport, touch] of [
        [24, { type: 'place', x: 0, y: -1, rotation: 0 }, { width: 390, height: 844 }, true],
        [78, { type: 'place', x: 1, y: 0, rotation: 1 }, { width: 1250, height: 840 }, false],
        [0, { type: 'place', x: 0, y: -1, rotation: 2 }, { width: 844, height: 390 }, false]
      ]) {
        const ctx = await browser.newContext({
          locale: touch ? 'ru-RU' : 'en-GB',
          hasTouch: touch,
          isMobile: touch,
          viewport
        });
        try {
          const p = await ctx.newPage();
          p.setDefaultTimeout(7500);
          await configure(p, base, 'tundra-clans', 'new-horizons', seed, touch, [move]);
          const tokens = p.locator('.role-token:visible');
          await tokens.first().waitFor();
          const camera = p.locator('.camera-tools');
          const metrics = await p.evaluate(() => {
            const rect = (n) => {
              const b = n.getBoundingClientRect();
              return { x: b.x, y: b.y, w: b.width, h: b.height };
            };
            const overlap = (a, b) =>
              Math.max(0, Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x)) *
              Math.max(0, Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y));
            const tools = rect(document.querySelector('.tile-tools')),
              camera = rect(document.querySelector('.camera-tools'));
            return {
              camera: overlap(tools, {
                x: camera.x - 4,
                y: camera.y - 4,
                w: camera.w + 8,
                h: camera.h + 8
              }),
              overlaps: [...document.querySelectorAll('.role-token:not([hidden])')].map((n) =>
                overlap(rect(n), tools)
              ),
              documentWidth: document.documentElement.scrollWidth,
              windowWidth: innerWidth
            };
          });
          assert.ok(metrics.camera < 1, 'toolbar and camera must not overlap');
          assert.ok(
            metrics.overlaps.every((n) => n < 1),
            'role controls must stay clear of anchored confirmation'
          );
          assert.ok(metrics.documentWidth <= metrics.windowWidth + 1);
          assert.equal((await record(p)).moves.length, 1);
          if (seed === 24) {
            const mixed = p.locator('.role-token.mixed:visible');
            assert.equal(await mixed.count(), 3);
            const key = await mixed.nth(1).getAttribute('data-spot');
            const opener = p.locator('[data-spot="' + key + '"]');
            await opener.press('Enter');
            assert.equal(await opener.getAttribute('aria-expanded'), 'true');
            assert.equal(await p.locator('.site-picker :focus').count(), 1);
            await p.keyboard.press('Escape');
            assert.equal(await opener.getAttribute('aria-expanded'), 'false');
            assert.equal(await opener.evaluate((el) => el === document.activeElement), true);
            await opener.click();
            const options = p.locator('.site-picker [data-role-choice]');
            assert.deepEqual((await options.allTextContents()).sort(), ['Рыбак', 'Хижина'].sort());
            const blocked = await p.evaluate(() => {
              const popup = document.querySelector('.site-picker').getBoundingClientRect();
              return [...document.querySelectorAll('.role-token,.map-tool')].filter((el) => {
                const rect = el.getBoundingClientRect();
                const overlaps =
                  rect.left < popup.right &&
                  rect.right > popup.left &&
                  rect.top < popup.bottom &&
                  rect.bottom > popup.top;
                return (
                  overlaps &&
                  !el.disabled &&
                  el.tabIndex >= 0 &&
                  getComputedStyle(el).visibility !== 'hidden' &&
                  !el.hidden
                );
              }).length;
            });
            assert.equal(blocked, 0);
            const desired = await options.first().getAttribute('data-role-choice');
            await options.first().click();
            await saveWindow(p, 'three-water-choice');
            assert.equal((await record(p)).moves.length, 1);
            await tool(p, 'confirm').click();
            assert.equal((await record(p)).moves[1].id, desired);
          } else if (seed === 78) {
            const hunter = p.locator('.role-token[aria-label="Hunter"]');
            await hunter.click();
            await saveWindow(p, 'tiger-site');
            await tool(p, 'confirm').click();
            assert.equal((await record(p)).moves[1].id, 'hunter:1');
            await saveWindow(p, 'tiger-occupied');
          } else {
            const all = await p.locator('#turn-panel .option').allTextContents();
            for (const role of ['Fisher', 'Hut', 'Gatherer', 'Hunter'])
              assert.ok(all.includes(role));
            await saveWindow(p, 'short-landscape-roles');
            assert.ok(await camera.isVisible());
          }
        } finally {
          await ctx.close();
        }
      }
    } finally {
      await browser?.close();
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
      await fs.rm(rooms, { recursive: true, force: true });
    }
  }
);

// Watchers can inspect and pin an occupied tile. They cannot stage or send a move,
// and a real second client advancing a host's board cancels an already-held pointer.
test(
  'observer pin and a late drop respect the real online seat and confirmed revision',
  { timeout: 85000 },
  async () => {
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-seat-drag-')),
      server = createRoomServer({ dist, dataDir: rooms, pollMs: 65 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const base = 'http://127.0.0.1:' + server.address().port + '/';
    let browser;
    try {
      browser = await chromium.launch();
      const hostContext = await browser.newContext({ viewport: { width: 1200, height: 810 } });
      const guestContext = await browser.newContext({
        locale: 'ru-RU',
        hasTouch: true,
        isMobile: true,
        viewport: { width: 390, height: 844 }
      });
      const h = await hostContext.newPage(),
        g = await guestContext.newPage();
      for (const p of [h, g]) p.setDefaultTimeout(8000);
      async function form(page, name, code) {
        await page.goto(base);
        await page.locator('#home-screen [data-do=setup]').click();
        await page.locator('[data-setup-tab=online]').click();
        if (code) {
          await page.locator('[data-room-tab=join]').click();
          await page.locator('[name=code]').fill(code);
        }
        await page.locator('[name=name]').fill(name);
        await page.locator('#setup-form button[type=submit]').click();
        await page.locator('.network-code').waitFor();
      }
      await form(h, 'Pine');
      const code = await h.locator('.network-code').textContent();
      await form(g, 'Willow', code.trim());
      await h.locator('[data-do=start-room]').click();
      await Promise.all([h.locator('#board').waitFor(), g.locator('#board').waitFor()]);
      const disk = async () =>
        JSON.parse(await fs.readFile(path.join(rooms, code.trim() + '.json'), 'utf8')).record.moves;
      const b = await g.locator('#board').boundingBox(),
        c = center(b);
      await g.locator('#board').press('ArrowRight');
      await g.keyboard.press('Enter');
      assert.equal(await g.locator('[data-do=inspect-hand]').count(), 0);
      assert.deepEqual(await disk(), []);
      const cdp = await guestContext.newCDPSession(g);
      await cdp.send('Input.dispatchTouchEvent', {
        type: 'touchStart',
        touchPoints: [{ x: c.x, y: c.y, id: 1 }]
      });
      await g.locator('#panel [data-room-pin]').waitFor();
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      await cdp.detach();
      await g.locator('#panel [data-room-pin]').click();
      assert.equal(await g.locator('#table-pin').inputValue(), '0,0');
      await saveWindow(h, 'online-host-before-drag');
      const hand = center(await h.locator('#hand').boundingBox()),
        board = center(await h.locator('#board').boundingBox());
      await h.mouse.move(hand.x, hand.y);
      await h.mouse.down();
      await h.mouse.move(board.x + 20, board.y, { steps: 10 });
      await h.locator('.drag-tile').waitFor();
      // Resume exactly the same private host seat from its normal durable checkpoint
      // and make one legal move on a second real HTTP client without changing window focus.
      await h.evaluate(async (base) => {
        const { RoomClient } = await import('./net/client.js');
        const { legalPlacements } = await import('./engine/index.js');
        const tiles = await (await fetch('./data/tiles.json')).json();
        const second = new RoomClient({ endpoint: base, storage: localStorage, tiles });
        try {
          await second.resume();
          const limit = performance.now() + 7000;
          while (!second.view?.connected && performance.now() < limit)
            await new Promise((resolve) => setTimeout(resolve, 30));
          if (!second.view?.connected) throw Error('Second real host seat did not reconnect');
          await second.move({ type: 'place', ...legalPlacements(second.view.game)[0] });
        } finally {
          second.disconnect();
        }
      }, base);
      await h.locator('.drag-tile').waitFor({ state: 'detached' });
      await h.mouse.up();
      assert.equal((await disk()).length, 1);
      assert.equal(await g.locator('#table-pin').inputValue(), '0,0');
      assert.equal(await g.locator('.tile-tools:visible').count(), 0);
      await g.keyboard.press('Escape');
      await saveWindow(g, 'online-guest-readonly');
      await guestContext.close();
      await hostContext.close();
    } finally {
      await browser?.close();
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
      await fs.rm(rooms, { recursive: true, force: true });
    }
  }
);
