import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium, firefox, webkit } from 'playwright';
import { createRoomServer } from './server.mjs';

async function fixture(t) {
  const dist = process.env.TUNDRA_TEST_DIST;
  assert.ok(dist, 'Provide the actual generated game site');
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-compat-'));
  const server = createRoomServer({ dist, dataDir: dir });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
    await fs.rm(dir, { recursive: true, force: true });
  });
  const engine = { chromium, firefox, webkit }[process.env.TUNDRA_BROWSER || 'chromium'];
  assert.ok(engine, 'Choose Chromium, Firefox or WebKit');
  const browser = await engine.launch();
  t.after(() => browser.close());
  return { browser, base: 'http://127.0.0.1:' + server.address().port + '/' };
}

// Keyboard play, rendering and board teardown work without recent convenience APIs.
// Chrome 83 also ignores event listener signal options, so track the real global pointer
// handlers across board exits while emulating that behavior in the supported CI browser.
test('a complete local turn survives absent convenience APIs and releases the previous board', async (t) => {
  const { browser, base } = await fixture(t);
  const context = await browser.newContext({
    viewport: { width: 844, height: 390 },
    serviceWorkers: 'block'
  });
  await context.addInitScript(() => {
    delete Element.prototype.replaceChildren;
    delete Array.prototype.at;
    delete Object.hasOwn;
    const handlers = new Map();
    const add = window.addEventListener,
      remove = window.removeEventListener;
    const tracked = (t) => ['pointerup', 'pointermove', 'pointercancel'].includes(t);
    window.addEventListener = function (type, listener, options) {
      if (tracked(type)) {
        if (!handlers.has(type)) handlers.set(type, new Set());
        handlers.get(type).add(listener);
      }
      if (options && typeof options === 'object') {
        const { signal, ...supported } = options;
        return add.call(this, type, listener, supported);
      }
      return add.call(this, type, listener, options);
    };
    window.removeEventListener = function (type, listener, options) {
      handlers.get(type)?.delete(listener);
      return remove.call(this, type, listener, options);
    };
    window.activeTableHandlers = () =>
      [...handlers.values()].reduce((sum, set) => sum + set.size, 0);
  });
  const page = await context.newPage(),
    errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  await page.goto(base);
  const start = page.locator('#home-screen [data-do=setup]');
  await start.waitFor();
  const baseline = await page.evaluate(() => window.activeTableHandlers());
  await start.click();
  await page.locator('#setup-form button[type=submit]').click();
  const board = page.locator('#board');
  await board.waitFor();
  const active = await page.evaluate(() => window.activeTableHandlers());
  assert.ok(active > baseline);
  const bounds = await page.evaluate(() => {
    const board = document.querySelector('#board').getBoundingClientRect(),
      layer = document.querySelector('.placement-layer').getBoundingClientRect();
    return [board.width, board.height, layer.width, layer.height];
  });
  assert.ok(bounds[0] > 100 && bounds[1] >= 160);
  assert.deepEqual(bounds.slice(2), bounds.slice(0, 2));
  await board.press('ArrowRight');
  const confirm = page.locator('.tile-tools [data-do=confirm]');
  await confirm.waitFor();
  for (let turn = 0; turn < 4 && !(await confirm.isEnabled()); turn++)
    await page.locator('.tile-tools [data-do=rotate]').click();
  assert.ok(await confirm.isEnabled());
  await confirm.click();
  await page.locator('.tile-tools [data-do=pass-here]').click();
  const record = () => page.evaluate(() => localStorage.getItem('tundra.local.v1'));
  const saved = await record();
  assert.equal(JSON.parse(saved).moves.length, 2);
  for (let visit = 0; visit < 2; visit++) {
    await page.locator('.game-return').press('Enter');
    await start.waitFor();
    assert.equal(await page.evaluate(() => window.activeTableHandlers()), baseline);
    await page.locator('[data-do=resume]').press('Enter');
    await board.waitFor();
    assert.equal(await page.evaluate(() => window.activeTableHandlers()), active);
    assert.equal(await record(), saved);
  }
  assert.ok(
    await page.evaluate(async () => {
      const { roleIcon } = await import('./placement-ui.js');
      return roleIcon('hut').includes('<svg') && roleIcon('__proto__') === '';
    })
  );
  assert.deepEqual(errors, []);
});

// A missing essential stops before requesting modules. A failed real module download
// displays a localized recovery action while the existing save stays byte-for-byte intact.
test('unsupported platforms and a broken module keep their saved data and show the recovery view', async (t) => {
  const { browser, base } = await fixture(t);
  for (const [language, missing] of [
    ['en', 'module'],
    ['ru', 'fetch'],
    ['en', 'dialog'],
    ['ru', 'resize'],
    ['en', 'append'],
    ['ru', 'download'],
    ['en', 'download']
  ]) {
    const context = await browser.newContext({ locale: language, serviceWorkers: 'block' });
    const saved = 'retained compatibility fixture';
    await context.addInitScript(
      ({ missing, saved }) => {
        localStorage.setItem('tundra.local.v1', saved);
        if (missing === 'module') delete HTMLScriptElement.prototype.noModule;
        if (missing === 'fetch') window.fetch = undefined;
        if (missing === 'dialog') HTMLDialogElement.prototype.showModal = undefined;
        if (missing === 'resize') window.ResizeObserver = undefined;
        if (missing === 'append') Element.prototype.append = undefined;
      },
      { missing, saved }
    );
    const p = await context.newPage();
    let appRequests = 0;
    p.on('request', (req) => {
      if (new URL(req.url()).pathname === '/app.js') appRequests++;
    });
    if (missing === 'download')
      await p.route('**/engine/topology.js', (route) => route.abort('failed'));
    await p.goto(base);
    await p.waitForFunction(() => document.documentElement.dataset.runtime === 'unavailable');
    const help = p.locator('#runtime-message');
    assert.equal(await help.isVisible(), true);
    assert.equal(await p.locator('main:visible').count(), 0);
    assert.equal(await p.locator('html').getAttribute('lang'), language);
    assert.equal(await p.evaluate(() => localStorage.getItem('tundra.local.v1')), saved);
    assert.equal(appRequests, missing === 'download' ? 1 : 0);
    if (missing === 'download')
      assert.match(
        await help.innerText(),
        language === 'ru' ? /сохранить местные партии/ : /keep your local games/
      );
    await context.close();
  }
});

// The saved 0.1.0 record and the old catalog form an independent compatibility contract.
// Modified catalog bytes or a genuinely invalid saved move must never be accepted or overwritten.
test('the 0.1.0 Ancient Trails archive opens from its canonical bytes and safely rejects invalid inputs', async (t) => {
  const { browser, base } = await fixture(t);
  const original = await fs.readFile(
    new URL('../android/app/src/test/resources/archive-0.1.0.json', import.meta.url),
    'utf8'
  );
  for (const mode of ['original', 'changed-catalog', 'bad-move']) {
    const context = await browser.newContext({
      locale: 'en-GB',
      serviceWorkers: 'block',
      viewport: { width: 390, height: 795 }
    });
    const saved =
      mode === 'bad-move'
        ? JSON.stringify({
            ...JSON.parse(original),
            moves: [{ type: 'place', x: 0, y: 0, rotation: 0 }]
          })
        : original;
    await context.addInitScript((raw) => localStorage.setItem('tundra.local.v1', raw), saved);
    const p = await context.newPage();
    if (mode === 'changed-catalog') {
      await p.route('**/data/tile_db.json', async (route) => {
        const response = await route.fetch(),
          doc = await response.json();
        doc.tiles[0].connections[0].assets.fish++;
        await route.fulfill({ response, json: doc });
      });
    }
    await p.goto(base);
    if (mode === 'original') {
      const resume = p.locator('#saved-area [data-do=resume]');
      await resume.waitFor();
      assert.match(await p.locator('#saved-area').textContent(), /HG Classic.*2 tiles/);
      await resume.click();
      assert.match(await p.locator('#turn-panel').innerText(), /Cedar/);
      assert.match(await p.locator('#turn-panel').innerText(), /Left in the deck: 77/);
      const hand = await p.evaluate(async () => {
        const { restoreGame } = await import('./engine/index.js');
        const tiles = JSON.parse(await (await fetch('./data/tile_db.json')).text());
        return restoreGame(localStorage.getItem('tundra.local.v1'), tiles).hand;
      });
      assert.equal(hand, 'REG_FOREST_BRIDGE_02');
      await p.locator('.game-return').press('Enter');
    } else {
      await p.locator('#saved-area [data-do=forget]').waitFor();
      assert.match(await p.locator('#saved-area').textContent(), /damaged or incompatible/i);
      assert.equal(await p.locator('#saved-area [data-do=resume]').count(), 0);
    }
    assert.equal(await p.evaluate(() => localStorage.getItem('tundra.local.v1')), saved);
    await context.close();
  }
});

// Check the real geometry on ordinary and gapless flex layouts. Some older engines also
// ignore logical padding shorthands, so the narrow camp must retain a real physical gutter.
test('camp controls retain visible separation at phone widths with and without native flex gaps', async (t) => {
  const { browser, base } = await fixture(t);
  for (const gapless of [false, true]) {
    const context = await browser.newContext({
      viewport: { width: 390, height: 795 },
      serviceWorkers: 'block'
    });
    const p = await context.newPage();
    if (gapless)
      await p.route('**/styles.css', async (route) => {
        const response = await route.fetch();
        await route.fulfill({
          response,
          body:
            (await response.text()) +
            '\ndiv[style*="row-gap"], .hero-actions, .hero-actions button, .mast-tools { row-gap:0!important; column-gap:0!important }'
        });
      });
    await p.goto(base);
    await p.locator('#home-screen [data-do=setup]').waitFor();
    for (const width of [390, 320]) {
      await p.setViewportSize({ width, height: 795 });
      const geometry = await p.evaluate(() => {
        const rect = (selector) => document.querySelector(selector).getBoundingClientRect();
        const a = rect('.hero-actions .primary'),
          b = rect('.hero-actions .glass');
        return {
          legacy: document.documentElement.classList.contains('no-flex-gap'),
          gutter: rect('.hero').left,
          buttonGap: Math.abs(a.top - b.top) > 2 ? b.top - a.bottom : b.left - a.right,
          iconGap:
            rect('.hero-actions .primary [data-i18n]').left -
            rect('.hero-actions .primary .icon').right,
          overflow: document.documentElement.scrollWidth > innerWidth + 1
        };
      });
      assert.equal(geometry.legacy, gapless);
      assert.ok(
        geometry.gutter >= 11 &&
          geometry.buttonGap >= 6 &&
          geometry.iconGap >= 4 &&
          !geometry.overflow,
        JSON.stringify(geometry)
      );
    }
    await context.close();
  }
});
