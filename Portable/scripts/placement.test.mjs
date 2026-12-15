import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium, firefox, webkit } from 'playwright';
import { createRoomServer } from './server.mjs';

const dist = process.env.TUNDRA_TEST_DIST;
const screenshotDir = process.env.TUNDRA_PLACEMENT_WINDOWS;
async function saveWindow(page, name) {
  if (!screenshotDir) return;
  await fs.mkdir(screenshotDir, { recursive: true });
  await page.locator('#game-screen').screenshot({ path: path.join(screenshotDir, name + '.png') });
}
async function configure(page, base, mode, deck, seed, tilt = false, moves = [], beforeRestore) {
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
  if (beforeRestore) await beforeRestore();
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

// The role ink has recognizable landmarks in both actual renderers. Blank samples catch a
// fish body/eye or old bow in place of the rod and diagonal hoof pairs.
async function checkRoleArt(page) {
  const result = await page.evaluate(async () => {
    const { paintOccupant } = await import('./placement-ui.js');
    const witnesses = {
      fisher: { ink: [[13, 87], [77, 15], [80, 51]], paper: [[51, 50], [17, 47]] },
      gatherer: { ink: [[50, 19], [11, 45], [50, 62]], paper: [[50, 32], [50, 73]] },
      hunter: { ink: [[24, 60], [28, 85], [54, 18], [69, 39]], paper: [[50, 50], [24, 20]] },
      hut: { ink: [[9, 83], [50, 51], [58, 8]], paper: [[21, 20], [50, 69]] }
    };
    const failures = [];
    for (const [role, samples] of Object.entries(witnesses)) {
      const svg = document.querySelector('.action-tags [data-figure="' + role + '"]');
      if (!svg) { failures.push(role + ' missing from the named choices'); continue; }
      const path = svg.querySelector('path').getAttribute('d');
      if (![...document.querySelectorAll('.role-token [data-figure="' + role + '"]')].some(
        (icon) => icon.querySelector('path').getAttribute('d') === path
      )) failures.push(role + ' missing from its board site');
      for (const surface of ['legend', 'occupied']) {
        const c = document.createElement('canvas').getContext('2d');
        c.canvas.width = c.canvas.height = 100;
        if (surface === 'legend') {
          const scale = 100 / svg.viewBox.baseVal.width;
          c.scale(scale, scale);
          c.strokeStyle = '#162b23';
          c.lineWidth = Number(svg.getAttribute('stroke-width'));
          c.lineCap = c.lineJoin = 'round';
          c.stroke(new Path2D(path));
        } else {
          // Map the actual painter's 28%-of-tile figure into the same 100-pixel inspection window.
          c.setTransform(100 / 0.28, 0, 0, 100 / 0.28, 50, 50);
          paintOccupant(c, 0, 0, role, '#ffffff');
        }
        for (const [kind, points] of Object.entries(samples)) {
          for (const [x, y] of points) {
            const [red, , , alpha] = c.getImageData(x, y, 1, 1).data;
            if ((alpha > 100 && red < 110) !== (kind === 'ink'))
              failures.push([surface, role, kind, x, y].join('/'));
          }
        }
      }
    }
    return failures;
  });
  assert.deepEqual(result, []);
}

// Holding or canceling a role never commits. The same dual-site and chooser respond under
// a real pointer with a stable 44px target and honor the live reduce-motion preference.
test('role motifs, physical presses and chosen sites agree on the real table', { timeout: 95000 }, async (t) => {
  const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-role-ink-'));
  const server = createRoomServer({ dist, dataDir: rooms, pollMs: 80 });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
    await fs.rm(rooms, { recursive: true, force: true });
  });
  const engine = { chromium, firefox, webkit }[process.env.TUNDRA_BROWSER || 'chromium'];
  assert.ok(engine);
  const browser = await engine.launch();
  t.after(() => browser.close());
  const base = 'http://127.0.0.1:' + server.address().port + '/';
  const page = await browser.newPage({ viewport: { width: 1130, height: 820 }, locale: 'en-GB' });
  await configure(page, base, 'tundra-clans', 'new-horizons', 0, false, [
    { type: 'place', x: 0, y: -1, rotation: 2 }
  ]);
  await page.locator('.role-token').first().waitFor();
  await checkRoleArt(page);
  for (const motion of ['no-preference', 'reduce']) {
    await page.emulateMedia({ reducedMotion: motion });
    await configure(page, base, 'tundra-clans', 'new-horizons', 24, false, [
      { type: 'place', x: 0, y: -1, rotation: 0 }
    ]);
    const site = page.locator('.role-token.mixed:visible').first();
    const before = await record(page);
    async function hold(button) {
      await button.scrollIntoViewIfNeeded();
      const box = await button.boundingBox();
      assert.ok(box.width >= 44 && box.height >= 44);
      const at = center(box);
      await page.mouse.move(at.x, at.y);
      await page.mouse.down();
      await page.waitForFunction(({ selector, moving }) => {
        const marks = [...document.querySelectorAll(selector + ':active .play-glyph')];
        return marks.length > 0 && marks.every((mark) => {
          const style = getComputedStyle(mark);
          return Number(style.opacity) <= 0.81 && (moving ? style.transform !== 'none' : style.transform === 'none');
        });
      }, { selector: await button.evaluate((b) => '.' + b.classList[0]), moving: motion === 'no-preference' });
      assert.deepEqual(await button.boundingBox(), box);
      assert.deepEqual(await record(page), before);
    }
    await hold(site);
    await page.mouse.move(2, 2);
    await page.mouse.up();
    assert.equal(await site.getAttribute('aria-expanded'), 'false');
    await site.press('Enter');
    const option = page.locator('.site-picker [data-role-choice^="fisher:"]');
    const id = await option.getAttribute('data-role-choice');
    const chooserInk = await option.locator('path').getAttribute('d');
    const namedInk = await page.locator('.action-tags [data-figure="fisher"] path').getAttribute('d');
    assert.equal(chooserInk, namedInk);
    await hold(option);
    if (motion === 'no-preference') await saveWindow(page, 'role-chooser-press');
    await page.mouse.up();
    const chosen = page.locator('.role-token[aria-pressed=true]');
    await chosen.waitFor();
    assert.equal(await chosen.getAttribute('aria-description'), 'Fisher');
    assert.equal(await chosen.locator('.chosen-figure path').getAttribute('d'), chooserInk);
    const animation = await chosen.locator('.figure-picked').evaluate((n) => getComputedStyle(n).animationName);
    assert.equal(animation, motion === 'reduce' ? 'none' : 'choose-figure');
    assert.deepEqual(await record(page), before);
    await tool(page, 'confirm').click();
    assert.equal((await record(page)).moves.at(-1).id, id);
    assert.equal(await page.locator('.figure-picked').count(), 0);
    if (motion === 'no-preference') await saveWindow(page, 'fisher-occupied');
  }
});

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
      // Long-poll delivery can replace the actionable hand node between an element
      // lookup and a second layout read. Resolve both real visible targets in one frame.
      const targets = await h.waitForFunction(() => {
        const board = document.querySelector('#board')?.getBoundingClientRect();
        const hand = document
          .querySelector('[data-do="inspect-hand"]:enabled #hand')
          ?.getBoundingClientRect();
        if (!board?.width || !board.height || !hand?.width || !hand.height) return false;
        const middle = (box) => ({ x: box.x + box.width / 2, y: box.y + box.height / 2 });
        return { hand: middle(hand), board: middle(board) };
      });
      const { hand, board } = await targets.jsonValue();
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

// Real completed games place player totals before awards, keep ties at equal rank, and
// leave an action phase with no usable figures one explicit adjacent Pass control.
test(
  'final standings, ties and the last-turn award disclosure reflect the confirmed game',
  { timeout: 50000 },
  async (t) => {
    const { createGame, exportGame, applyMove, legalPlacements, legalActions } = await import(
      '../engine/index.js'
    );
    const tileDb = JSON.parse(
      await fs.readFile(new URL('../../Specs/tile_db_new.json', import.meta.url))
    );
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-results-'));
    const server = createRoomServer({ dist, dataDir: rooms });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(async () => {
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
      await fs.rm(rooms, { recursive: true, force: true });
    });
    const browser = await chromium.launch();
    t.after(() => browser.close());
    let noPieces;
    for (const [seed, language, viewport, expected] of [
      [
        24,
        'ru-RU',
        { width: 390, height: 844 },
        [
          ['1', 'Cedar', '54'],
          ['2', 'Birch', '30'],
          ['3', 'Alder', '20']
        ]
      ],
      [
        35,
        'en-GB',
        { width: 1280, height: 840 },
        [
          ['1', 'Cedar', '28'],
          ['1', 'Alder', '28'],
          ['3', 'Birch', '20']
        ]
      ]
    ]) {
      const context = await browser.newContext({ locale: language, viewport });
      const p = await context.newPage();
      await p.goto('http://127.0.0.1:' + server.address().port + '/');
      await p.locator('#home-screen [data-do=setup]').waitFor();
      let game = createGame({
        mode: 'tundra-clans',
        tiles: tileDb,
        seed,
        players: ['Birch', 'Cedar', 'Alder']
      });
      while (game.phase !== 'finished') {
        const moves = game.phase === 'place' ? legalPlacements(game) : legalActions(game);
        if (!noPieces && game.phase === 'action' && moves.length === 1 && moves[0].role === 'pass')
          noPieces = exportGame(game);
        game = applyMove(
          game,
          game.phase === 'place'
            ? { type: 'place', ...moves[(game.moves.length * 13 + 3) % moves.length] }
            : { type: 'action', id: moves[0].id }
        );
      }
      const resume = async (doc) => {
        await p.evaluate(
          (doc) =>
            localStorage.setItem(
              'tundra.local.v1',
              JSON.stringify({ ...doc, deck: 'new-horizons' })
            ),
          doc
        );
        await p.reload();
        await p.locator('[data-do=resume]').click();
        await p.locator('#board').waitFor();
      };
      await resume(exportGame(game));
      const table = p.locator('.standings');
      const rows = await table
        .locator('tbody tr')
        .evaluateAll((nodes) => nodes.map((tr) => [...tr.cells].map((td) => td.textContent)));
      assert.deepEqual(rows, expected);
      assert.deepEqual(
        await p.locator('.result-title').innerText(),
        seed === 35 ? 'Tie · Cedar, Alder' : 'Победа · Cedar'
      );
      assert.equal(await p.locator('.score-box').isVisible(), false);
      const details = p.locator('.final-awards');
      assert.equal(await details.getAttribute('open'), null);
      assert.equal(await details.locator('dl').isVisible(), false);
      if (viewport.width === 390) {
        const standings = await table.boundingBox(),
          board = await p.locator('#board').boundingBox();
        assert.ok(standings.y + standings.height < board.y);
      }
      await saveWindow(p, seed === 35 ? 'finished-clans-tied' : 'finished-ranked-phone');
      await details.locator('summary').press('Enter');
      assert.equal(await details.locator('dl').isVisible(), true);
      const amounts = (await details.locator('dd span').allTextContents())
        .flatMap((awards) => awards.split(', '))
        .sort();
      assert.deepEqual(
        amounts,
        game.events
          .filter((event) => event.points > 0)
          .map((event) => '+' + event.points)
          .sort()
      );
      assert.equal((await record(p)).moves.length, game.moves.length);
      if (seed === 24) {
        assert.ok(noPieces);
        await resume(noPieces);
        const pass = p.locator('.tile-tools [data-do=pass-here]');
        await pass.waitFor();
        assert.equal(await p.locator('.tile-tools [data-do=nearby-sites]').count(), 0);
        assert.equal(await pass.isEnabled(), true);
        await pass.click();
        assert.equal((await record(p)).moves.length, noPieces.moves.length + 1);
      }
      await context.close();
    }
  }
);

// A real crowded action phase must preserve label bounds, 44px targets, board state,
// and keyboard focus as the player increases text size and opens the nearby picker.
test(
  'large text reflows the actual nearby role choices without hiding a label or changing a turn',
  { timeout: 50000 },
  async (t) => {
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-large-roles-'));
    const server = createRoomServer({ dist, dataDir: rooms });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(async () => {
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
      await fs.rm(rooms, { recursive: true, force: true });
    });
    const browser = await chromium.launch();
    t.after(() => browser.close());
    for (const [w, h, fontSize, locale, forcedColors] of [
      [320, 640, 26, 'ru-RU', 'none'],
      [375, 812, 32, 'ru-RU', 'none'],
      [390, 844, 32, 'en-GB', 'active']
    ]) {
      const context = await browser.newContext({
        viewport: { width: w, height: h },
        locale,
        forcedColors,
        reducedMotion: 'reduce'
      });
      const p = await context.newPage();
      await configure(
        p,
        'http://127.0.0.1:' + server.address().port + '/',
        'tundra-clans',
        'new-horizons',
        24,
        false,
        [{ type: 'place', x: 0, y: -1, rotation: 0 }]
      );
      const initial = await record(p),
        trigger = p.locator('.tile-tools [data-do=nearby-sites]');
      await trigger.waitFor();
      await trigger.focus();
      await p.evaluate((size) => {
        document.documentElement.style.fontSize = size + 'px';
      }, fontSize);
      await p.waitForFunction(
        () =>
          getComputedStyle(document.querySelector('.action-tags')).gridTemplateColumns.split(' ')
            .length === 1
      );
      const measure = () =>
        p.evaluate(() => {
          const violations = [];
          for (const b of document.querySelectorAll(
            '.tile-tools button,.role-spots button,.action-tags button,.site-picker button'
          )) {
            const box = b.getBoundingClientRect();
            if (!box.width || !box.height || getComputedStyle(b).visibility === 'hidden') continue;
            if (
              box.width < 43.9 ||
              box.height < 43.9 ||
              b.scrollWidth > b.clientWidth + 1 ||
              b.scrollHeight > b.clientHeight + 1
            )
              violations.push(b.textContent);
            const range = document.createRange();
            for (const node of b.childNodes) {
              if (node.nodeType !== Node.TEXT_NODE || !node.textContent.trim()) continue;
              range.selectNodeContents(node);
              for (const rect of range.getClientRects()) {
                if (
                  rect.left < box.left - 1 ||
                  rect.right > box.right + 1 ||
                  rect.top < box.top - 2 ||
                  rect.bottom > box.bottom + 2
                )
                  violations.push(node.textContent);
              }
            }
          }
          return { violations, overflow: document.documentElement.scrollWidth > innerWidth + 1 };
        });
      assert.deepEqual(await measure(), { violations: [], overflow: false });
      assert.equal(await trigger.evaluate((b) => b === document.activeElement), true);
      if (forcedColors === 'active') {
        const heading = await p.evaluate(() => {
          const palette = document.createElement('span');
          palette.style.cssText = 'forced-color-adjust:none;background-color:Canvas;color:CanvasText';
          document.body.append(palette);
          const matches = getComputedStyle(document.querySelector('.game-title')).color === getComputedStyle(palette).color &&
            getComputedStyle(document.querySelector('.game-head')).backgroundColor === getComputedStyle(palette).backgroundColor;
          palette.remove();
          return matches;
        });
        assert.equal(heading, true);
      }
      await saveWindow(p, 'large-type-actions-' + locale + '-' + w);
      await p.keyboard.press('Enter');
      await p.locator('.site-picker button:focus').waitFor();
      assert.equal(await trigger.getAttribute('aria-expanded'), 'true');
      assert.deepEqual(await measure(), { violations: [], overflow: false });
      if (forcedColors === 'active') {
        const role = p.locator('.site-picker [data-map-role=fisher]');
        await role.scrollIntoViewIfNeeded();
        const pos = center(await role.boundingBox());
        await p.mouse.move(pos.x, pos.y);
        await p.mouse.down();
        assert.deepEqual(await role.evaluate((n) => {
          const icon = getComputedStyle(n.querySelector('svg'));
          return [icon.opacity, icon.transform, getComputedStyle(n).outlineWidth];
        }), ['1', 'none', '2px']);
        await p.mouse.move(2, 2);
        await p.mouse.up();
      }
      await saveWindow(p, 'large-type-roles-' + locale + '-' + w);
      await p.keyboard.press('Escape');
      assert.equal(await trigger.getAttribute('aria-expanded'), 'false');
      assert.equal(await trigger.evaluate((b) => b === document.activeElement), true);
      assert.deepEqual(await record(p), initial);
      await context.close();
    }
  }
);

// Both catalogs have a genuine three-arm lake. Its role names stay compact on
// screen while a keyboard player can identify and confirm a specific physical site.
test('repeated roles name each site and keep the keyboard on the chosen role', async (t) => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-spoken-sites-'));
  const server = createRoomServer({ dist, dataDir });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
    await fs.rm(dataDir, { recursive: true, force: true });
  });
  const base = 'http://127.0.0.1:' + server.address().port + '/';
  const engine = { chromium, firefox, webkit }[process.env.TUNDRA_BROWSER || 'chromium'];
  const browser = await engine.launch();
  t.after(() => browser.close());
  for (const [mode, deck, seed] of [
    ['tundra-clans', 'new-horizons', 24],
    ['hg-classic', 'ancient-trails', 20]
  ]) {
    for (const lang of ['en', 'ru']) {
      const ctx = await browser.newContext({
        locale: lang, viewport: { width: 384, height: 768 }, serviceWorkers: 'block'
      });
      try {
        const p = await ctx.newPage();
        p.setDefaultTimeout(5000);
        let releaseAnchors;
        const held = new Promise((resolve) => { releaseAnchors = resolve; });
        const holdAnchors = () => p.route('**/data/first-light-anchors.json', async (route) => {
          await held;
          await route.continue();
        });
        // The first actual First Light painting is requested only after the restored board adopts its anchors.
        const finishAnchors = async () => {
          if (deck !== 'ancient-trails') return;
          const painted = p.waitForRequest(/\/classic\/first-light\/[^/]+\.png$/);
          releaseAnchors();
          await painted;
          await p.evaluate(() => new Promise(requestAnimationFrame));
        };
        await configure(p, base, mode, deck, seed, false, [
          { type: 'place', x: 0, y: -1, rotation: 0 }
        ], deck === 'ancient-trails' ? holdAnchors : undefined);
        const label = (i) => (lang === 'en' ? 'site ' + i + ' of 5' : 'участок ' + i + ' из 5');
        const hunter = lang === 'en' ? 'Hunter' : 'Охотник',
          hut = lang === 'en' ? 'Hut' : 'Хижина',
          mixed = (lang === 'en' ? 'Fisher' : 'Рыбак') + ' / ' + hut;
        const spots = p.locator('.role-spots');
        for (let i = 1; i <= 5; i++) {
          const name = i < 4 ? mixed : hunter;
          const marker = spots.getByRole('button', { name: name + ', ' + label(i), exact: true });
          await marker.waitFor();
          assert.equal(await marker.getAttribute('title'), name);
        }
        const second = spots.getByRole('button', { name: mixed + ', ' + label(2), exact: true });
        const trigger = await second.elementHandle();
        await second.press('Enter');
        const choice = p
          .locator('.site-picker')
          .getByRole('button', { name: hut + ', ' + label(2), exact: true });
        assert.equal(await choice.innerText(), hut);
        assert.equal(await p.locator('.site-picker :focus').count(), 1);
        if (lang === 'en') {
          const option = await p.locator('.site-picker :focus').elementHandle();
          await finishAnchors();
          assert.equal(await option.evaluate((el) => el === document.activeElement), true);
        }
        await p.keyboard.press('Escape');
        assert.equal(await trigger.evaluate((el) => el === document.activeElement), true);
        let selected;
        if (lang === 'en') {
          await p.keyboard.press('Enter');
          await choice.press('Enter');
          selected = 'hut:1';
        } else {
          const firstHunter = spots.getByRole('button', {
            name: hunter + ', ' + label(4),
            exact: true
          });
          const original = await firstHunter.elementHandle();
          await p.locator('[data-do=nearby-sites]').press('Enter');
          await p
            .locator('.site-picker')
            .getByRole('button', { name: hunter, exact: true })
            .press('Enter');
          // Filtering only highlights existing sites. Its actual focused button must survive paint.
          await finishAnchors();
          await p.evaluate(() => new Promise(requestAnimationFrame));
          assert.equal(await original.evaluate((el) => el === document.activeElement), true);
          assert.equal(await p.locator('#turn-panel [data-role-group=hunter]').getAttribute('aria-pressed'), 'true');
          await p.keyboard.press('Tab');
          const last = spots.getByRole('button', { name: hunter + ', ' + label(5), exact: true });
          assert.equal(await last.evaluate((el) => el === document.activeElement), true);
          await p.keyboard.press('Enter');
          selected = 'hunter:4';
        }
        assert.equal(
          (await record(p)).moves.length,
          1,
          'Naming or choosing a site must not commit an action'
        );
        // Both a mixed-site choice and an individual site lead directly to explicit confirmation.
        assert.equal(await tool(p, 'confirm').evaluate((el) => el === document.activeElement), true);
        await p.keyboard.press('Enter');
        assert.equal((await record(p)).moves[1].id, selected);
      } finally {
        await ctx.close();
      }
    }
  }
});

// Compare painted pixels with the actual badge discs. Omitting one source clue
// from a second procedural rendering gives its footprint at the true map rotation.
test('all four tiger rotations keep the animal and menhir visible through a hunter choice', async (t) => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-clue-coverage-'));
  const server = createRoomServer({ dist, dataDir });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    await fs.rm(dataDir, { recursive: true, force: true });
  });
  const engine = { chromium, firefox, webkit }[process.env.TUNDRA_BROWSER || 'chromium'];
  const browser = await engine.launch();
  t.after(() => browser.close());
  const base = 'http://127.0.0.1:' + server.address().port + '/';
  const catalog = JSON.parse(await fs.readFile(path.join(dist, 'data', 'tiles.json'), 'utf8'));
  const def = catalog.tiles.find((tile) => tile.id === 'REG_FOREST_WNE_MENHIR_TIGER_01');
  assert.ok(def, 'The captured artwork must come from the packaged catalog');
  for (const [x, y, rotation, width] of [
    [0, 1, 0, 320],
    [1, 0, 1, 384],
    [-1, 0, 2, 1100],
    [0, 1, 3, 320]
  ]) {
    const c = await browser.newContext({
      locale: 'ru',
      viewport: { width, height: 768 },
      reducedMotion: 'reduce'
    });
    try {
      await c.addInitScript(() => {
        // Observe the drawing transform without changing a pixel or activating a control.
        const proto = CanvasRenderingContext2D.prototype,
          fill = proto.fillRect,
          arc = proto.arc;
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
      });
      const p = await c.newPage();
      await configure(p, base, 'tundra-clans', 'new-horizons', 78);
      const target = await mapPoint(p, x, y, false);
      await p.mouse.click(target.x, target.y);
      for (let turn = 0; turn < rotation; turn++) await tool(p, 'rotate').click();
      await tool(p, 'confirm').click();
      const pin = p.locator('.role-spots').getByRole('button', { name: 'Охотник', exact: true });
      await pin.waitFor();
      const wholeWord = await p
        .locator('.action-tags .option')
        .filter({ hasText: 'Собиратель' })
        .evaluate((el) => {
          const text = [...el.childNodes].find((n) => n.nodeType === 3 && n.textContent.trim());
          const ink = document.createRange();
          ink.selectNodeContents(text);
          const box = el.getBoundingClientRect();
          return (
            ink.getClientRects().length === 1 &&
            ink.getBoundingClientRect().right <= box.right &&
            box.height >= 44
          );
        });
      assert.ok(wholeWord, 'the Russian role must fit as a whole word in a usable target');
      const coverage = async (settled) =>
        p.evaluate(
          async ({ x, y, rotation, settled, def }) => {
            const { fullNorthernPainting, drawRotated } = await import('./visuals/art.js');
            const board = document.querySelector('#board'),
              bb = board.getBoundingClientRect(),
              m = window.drawnMap;
            const discs = settled
              ? [
                  {
                    x: window.drawnFigure.e,
                    y: window.drawnFigure.f,
                    rx: 0.165 * window.drawnFigure.a,
                    ry: 0.165 * window.drawnFigure.d
                  }
                ]
              : [...document.querySelectorAll('.role-token:not([hidden])')].map((e) => {
                  const b = e.getBoundingClientRect();
                  return {
                    x: b.x - bb.x + b.width / 2,
                    y: b.y - bb.y + b.height / 2,
                    rx: b.width / 2,
                    ry: b.height / 2
                  };
                });
            function render(tile) {
              const canvas = document.createElement('canvas');
              canvas.width = board.width;
              canvas.height = board.height;
              const ctx = canvas.getContext('2d');
              ctx.setTransform(m.a, m.b, m.c, m.d, m.e, m.f);
              drawRotated(ctx, fullNorthernPainting(tile), x + 0.008, y + 0.008, 0.984, rotation);
              return ctx.getImageData(0, 0, canvas.width, canvas.height).data;
            }
            const original = render(def);
            return ['TIGER', 'menhir'].map((mark) => {
              const altered = structuredClone(def);
              for (const connection of altered.connections) {
                if (mark === 'TIGER')
                  connection.assets.animals = connection.assets.animals.filter((a) => a !== mark);
                else connection.assets.menhir = false;
              }
              const background = render(altered);
              let ink = 0,
                under = 0;
              for (let i = 0; i < original.length; i += 4) {
                const difference = Math.max(
                  Math.abs(original[i] - background[i]),
                  Math.abs(original[i + 1] - background[i + 1]),
                  Math.abs(original[i + 2] - background[i + 2])
                );
                if (difference < 12) continue;
                ink++;
                const px = ((i / 4) % board.width) + 0.5,
                  py = Math.floor(i / 4 / board.width) + 0.5;
                if (discs.some((d) => ((px - d.x) / d.rx) ** 2 + ((py - d.y) / d.ry) ** 2 < 1))
                  under++;
              }
              return { mark, ink, under };
            });
          },
          { x, y, rotation, settled, def }
        );
      for (const q of await coverage(false)) {
        assert.ok(q.ink > 35);
        assert.equal(
          q.under,
          0,
          'A selectable badge covered ' + q.mark + ' at rotation ' + rotation
        );
      }
      assert.equal(await pin.evaluate((e) => e.getBoundingClientRect().width >= 44), true);
      await pin.press('Enter');
      await tool(p, 'confirm').press('Enter');
      assert.equal((await record(p)).moves[1].id, 'hunter:1');
      await p.waitForFunction(() => !!window.drawnFigure);
      for (const q of await coverage(true)) {
        assert.ok(q.ink > 12);
        assert.equal(q.under, 0, 'A settled hunter covered ' + q.mark + ' at rotation ' + rotation);
      }
    } finally {
      await c.close();
    }
  }
});
