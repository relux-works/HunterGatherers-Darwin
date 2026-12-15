import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createHash } from 'node:crypto';
import path from 'node:path';
import os from 'node:os';
import fs from 'node:fs/promises';
import { chromium, firefox, webkit } from 'playwright';
import { createRoomServer } from './server.mjs';
import {
  createGame,
  applyMove,
  exportGame,
  legalActions,
  legalPlacements
} from '../engine/index.js';

const dist = process.env.TUNDRA_TEST_DIST;
const schemes = ['summer', 'ochre', 'snow', 'aurora'];
const tiles = JSON.parse(
  await fs.readFile(new URL('../../Specs/tile_db_new.json', import.meta.url))
);
const root = new URL('../atelier/', import.meta.url);
const anchors = JSON.parse(await fs.readFile(new URL('anchors.json', root), 'utf8'));

// The independent owner manifest protects all 547 original files, including every token
// and reference mark. The offline worker must also include each exact, individually addressable file.
test('all supplied SVGs and placement data retain their original bytes and enter the offline build', async () => {
  const files = (await fs.readdir(root, { recursive: true, withFileTypes: true }))
    .filter((f) => f.isFile())
    .map((f) => path.relative(new URL(root).pathname, path.join(f.parentPath, f.name)))
    .sort();
  assert.equal(files.length, 547);
  const manifest = createHash('sha256');
  const sw = await fs.readFile(path.join(dist, 'sw.js'), 'utf8');
  for (const name of files) {
    const src = await fs.readFile(new URL(name, root));
    assert.deepEqual(await fs.readFile(path.join(dist, 'atelier', name)), src, name);
    manifest.update(createHash('sha256').update(src).digest('hex') + '  ' + name + '\n');
    assert.ok(sw.includes('"atelier/' + name + '"'), name);
  }
  assert.equal(
    manifest.digest('hex'),
    '205ce5b96aeda9d7ee35e75573d5e2acd1c5be6dd4f04413bfc01c09d4ea0675'
  );
  const ids = tiles.tiles.map((t) => t.id).sort();
  for (const scheme of schemes)
    assert.deepEqual(
      files.filter((n) => n.startsWith(scheme + '/')).map((n) => path.basename(n, '.svg')),
      ids
    );
  assert.deepEqual(Object.keys(anchors).sort(), ids);
  for (const tile of tiles.tiles)
    assert.deepEqual(
      anchors[tile.id].features.map((f) => f.connection_id).sort((a, b) => a - b),
      tile.connections
        .filter((c) => c.type !== 'LAKE')
        .map((c) => c.id)
        .sort((a, b) => a - b)
    );
  const companion = await fs.readFile(new URL('../atelier-clues.json', import.meta.url));
  assert.deepEqual(await fs.readFile(path.join(dist, 'data/atelier-clues.json')), companion);
  assert.equal(JSON.parse(companion).version, 1);
});

async function site(t) {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-atelier-'));
  const server = createRoomServer({ dist, dataDir: dir, gameSeed: () => 7, pollMs: 100 });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    await fs.rm(dir, { recursive: true, force: true });
  });
  const engine = { chromium, firefox, webkit }[process.env.TUNDRA_BROWSER || 'chromium'];
  const browser = await engine.launch();
  t.after(() => browser.close());
  return { browser, base: 'http://127.0.0.1:' + server.address().port + '/', dir };
}
const key = 'tundra.local.v1',
  prefs = 'tundra.preferences.v1';
async function settings(page) {
  if (await page.locator('#game-screen').isVisible()) {
    await page.locator('[data-do=game-menu]').click();
    await page.locator('#panel [data-do=settings]').click();
  } else await page.locator('.masthead [data-do=settings]').click();
  return page.locator('#panel');
}
const close = (page) => page.locator('#panel .panel-heading [data-do=close]').click();
const look = (p, id) => p.locator('.art-choice input[value="' + id + '"]');
const screenshot = async (p, name) => {
  if (process.env.TUNDRA_ATELIER_WINDOWS)
    await p.screenshot({ path: path.join(process.env.TUNDRA_ATELIER_WINDOWS, name + '.png') });
};

// Real settings preserve the defaults and two independent preferences. Changing a
// visual radio is entirely local, works by keyboard, and leaves even an old journal untouched.
test('the visual sampler remembers each mode and explains the selected wildlife', async (t) => {
  const { browser, base } = await site(t);
  const c = await browser.newContext({ locale: 'ru', viewport: { width: 384, height: 800 } });
  try {
    const p = await c.newPage();
    await p.goto(base);
    const panel = await settings(p);
    assert.equal(await panel.locator('[name=pref-look]:checked').inputValue(), 'northern');
    assert.equal(await panel.getByRole('radio').count(), 5);
    await look(p, 'summer').focus();
    await p.keyboard.press('Space');
    await p.keyboard.press('ArrowRight');
    assert.ok(await look(p, 'ochre').isChecked());
    await close(p);
    await p.locator('[data-pack=hg-classic]').click();
    await settings(p);
    assert.equal(await panel.locator('[name=pref-look]:checked').inputValue(), 'woodcut');
    assert.equal(await panel.getByRole('radio').count(), 8);
    await look(p, 'living-ink').check();
    await look(p, 'aurora').check();
    assert.equal(
      await p.evaluate((k) => JSON.parse(localStorage.getItem(k)).skin, prefs),
      'living-ink'
    );
    const images = await panel.locator('.art-choice img').evaluateAll(async (xs) => {
      await Promise.all(xs.map((x) => x.decode()));
      return xs.map((x) => x.naturalWidth);
    });
    assert.ok(images.every((n) => n > 0));
    await screenshot(p, 'sampler-classic-ru');
    await close(p);
    await p.reload();
    await settings(p);
    assert.ok(await look(p, 'aurora').isChecked());
    await close(p);
    await p.locator('.hero-actions [data-do=guide]').click();
    await panel.locator('summary').filter({ hasText: 'Звери и рыбы' }).click();
    assert.equal(
      await panel.locator('.field-specimens').first().getByText('Рысь', { exact: false }).count(),
      1
    );
    assert.ok(await panel.locator('img[src="atelier/wildlife/aurora-riverfish.svg"]').isVisible());
    await close(p);
    await p.locator('[data-pack=tundra-clans]').click();
    await settings(p);
    assert.ok(await look(p, 'ochre').isChecked());
    assert.equal(await p.evaluate((k) => localStorage.getItem(k), key), null);
  } finally {
    await c.close();
  }
});

// Passive observation of the exact source drawn onto the game canvas makes a
// fallback image, a rotated token and an incorrect overlay independently detectable.
function observe() {
  const sources = new WeakMap(),
    proto = CanvasRenderingContext2D.prototype,
    draw = proto.drawImage,
    fill = proto.fillRect;
  window.rendered = new Map();
  window.plateDecodes = new Map();
  proto.fillRect = function (x, y, w, h) {
    if (
      this.canvas.id === 'board' &&
      x === 0 &&
      y === 0 &&
      w === this.canvas.clientWidth &&
      h === this.canvas.clientHeight
    )
      window.rendered.clear();
    if (this.canvas.id === 'board' && w === 0.98 && (h === 0.98 || h === 1.06))
      window.field = this.getTransform().toJSON();
    return fill.apply(this, arguments);
  };
  proto.drawImage = function (image, ...args) {
    const original = image.currentSrc || image.src;
    const source = original || sources.get(image);
    if (
      original &&
      !this.canvas.id &&
      /\/atelier\/(summer|ochre|snow|aurora)\//.test(new URL(original).pathname)
    ) {
      const key = new URL(original).pathname + '@' + this.canvas.width;
      window.plateDecodes.set(key, (window.plateDecodes.get(key) || 0) + 1);
    }
    if (source) {
      sources.set(this.canvas, source);
      if (this.canvas.id === 'hand') window.heldPainting = new URL(source).pathname;
      if (this.canvas.id === 'board')
        window.rendered.set(new URL(source).pathname, {
          width: image.width,
          transform: this.getTransform().toJSON(),
          dest: args.slice(-4)
        });
    }
    return draw.apply(this, arguments);
  };
}
async function configure(p, base, mode, scheme, game) {
  await p.addInitScript(observe);
  await p.goto(base);
  await p.evaluate(
    ({ record, mode, scheme }) => {
      localStorage.setItem('tundra.local.v1', JSON.stringify({ ...record, deck: 'new-horizons' }));
      localStorage.setItem(
        'tundra.preferences.v1',
        JSON.stringify({
          mode,
          tundraSkin: scheme,
          classicSeason: scheme,
          skin: 'woodcut',
          language: 'en'
        })
      );
    },
    { record: exportGame(game), mode, scheme }
  );
  await p.reload();
  await p.locator('#saved-area [data-do=resume]').click();
}
const expectedPath = (scheme, id) => '/atelier/' + scheme + '/' + id + '.svg';

// Drive genuine placement, role choice and confirmation. Each scheme uses the
// authored connection ID (not its array position), a square upright token at the
// supplied size, and a single winter border only in the cold Tundra games.
test('seasonal figures rotate around the painting while their portraits stay upright', async (t) => {
  const { browser, base } = await site(t);
  for (const [index, scheme] of schemes.entries())
    for (const mode of ['tundra-clans', 'hg-classic']) {
      const c = await browser.newContext({
        locale: 'en',
        viewport: { width: index % 2 ? 384 : 1100, height: 800 },
        reducedMotion: 'reduce'
      });
      try {
        const p = await c.newPage();
        p.setDefaultTimeout(7500);
        const game = createGame({
          mode,
          tiles,
          seed: index === 1 ? 0 : 7,
          players: ['Birch', 'Cedar']
        });
        const move = legalPlacements(game).find((p) => p.rotation === index);
        assert.ok(move);
        await configure(p, base, mode, scheme, game);
        await p.waitForFunction(
          (src) => window.rendered.has(src),
          expectedPath(scheme, 'START_01')
        );
        await p.waitForFunction(
          (src) => window.heldPainting === src,
          expectedPath(scheme, game.hand)
        );
        const hand = p.locator('#hand');
        assert.ok(await hand.isVisible());
        const point = await p.evaluate(({ x, y }) => {
          const b = document.querySelector('#board').getBoundingClientRect(),
            m = window.field;
          return [b.x + m.e + (x + 0.5) * m.a, b.y + m.f + (y + 0.5) * m.d];
        }, move);
        await p.mouse.click(...point);
        const tools = p.locator('.tile-tools');
        for (let i = 0; i < move.rotation; i++) await tools.locator('[data-do=rotate]').click();
        const ok = tools.locator('[data-do=confirm]');
        await ok.click();
        await p.waitForFunction((src) => window.rendered.has(src), expectedPath(scheme, game.hand));
        const spot = p.locator('[data-spot="' + move.x + ',' + move.y + '/0"]');
        await spot.waitFor();
        assert.ok(
          await spot.evaluate(
            (el) => el.getBoundingClientRect().width >= 44 && !!el.getAttribute('aria-label')
          )
        );
        await spot.press('Enter');
        await p.locator('.site-picker [data-role-choice="hut:0"]').press('Enter');
        assert.equal(
          await p.evaluate((k) => JSON.parse(localStorage.getItem(k)).moves.length, key),
          1
        );
        await ok.press('Enter');
        const sprite = '/atelier/tokens/' + scheme + '-hut-yellow.svg';
        await p.waitForFunction((src) => window.rendered.has(src), sprite);
        const raw = await p.evaluate((k) => localStorage.getItem(k), key);
        assert.equal(JSON.parse(raw).moves[1].id, 'hut:0');
        if (mode === 'tundra-clans' && ['snow', 'aurora'].includes(scheme)) {
          await p.waitForFunction(() => window.rendered.has('/atelier/overlays/winter-camp.svg'));
        }
        const position = anchors[game.hand].features.find((f) => f.connection_id === 0);
        const result = await p.evaluate(
          ({ sprite, position, move }) => {
            const observation = window.rendered.get(sprite),
              m = window.field,
              t = observation.transform,
              d = observation.dest;
            let u = position.x,
              v = position.y;
            for (let i = 0; i < move.rotation; i++) [u, v] = [1 - v, u];
            const x = move.x + 0.008 + 0.984 * u,
              y = move.y + 0.008 + 0.984 * v;
            return {
              offset: Math.hypot(t.e - (m.e + x * m.a), t.f - (m.f + y * m.d)),
              size: Math.abs(d[2] * t.a - 0.984 * position.size * m.a),
              upright: t.a > 0 && t.d > 0 && Math.abs(t.b) + Math.abs(t.c) < 0.001,
              flat: Math.abs(t.a * d[2] - t.d * d[3]),
              overlay: window.rendered.has('/atelier/overlays/winter-camp.svg')
            };
          },
          { sprite, position, move }
        );
        assert.ok(
          result.offset < 1 && result.size < 1 && result.upright && result.flat < 1,
          scheme + JSON.stringify(result)
        );
        assert.equal(
          result.overlay,
          mode === 'tundra-clans' && ['snow', 'aurora'].includes(scheme)
        );
        if (mode === 'tundra-clans') await screenshot(p, 'board-' + scheme);
        await p.reload();
        await p.locator('[data-do=resume]').click();
        await p.waitForFunction((src) => window.rendered.has(src), sprite);
        assert.equal(await p.evaluate((k) => localStorage.getItem(k), key), raw);
      } finally {
        await c.close();
      }
    }
});

// A real Node room has one move log even if the two browser seats choose different artwork.
// Forest, river and ice-clan images are local display preferences, including after a cold join.
test('a shared table keeps independent seasonal preferences and the server’s real connection', async (t) => {
  const { browser, base, dir } = await site(t);
  const hctx = await browser.newContext({ locale: 'en', viewport: { width: 1180, height: 800 } }),
    gctx = await browser.newContext({ locale: 'ru', viewport: { width: 390, height: 800 } });
  try {
    const h = await hctx.newPage(),
      g = await gctx.newPage();
    let code;
    for (const [p, theme, name] of [
      [h, 'ochre', 'Willow'],
      [g, 'snow', 'Birch']
    ]) {
      await p.addInitScript(observe);
      await p.goto(base);
      await settings(p);
      await look(p, theme).check();
      await close(p);
      await p.locator('.hero-actions [data-do=setup]').click();
      await p.locator('[data-setup-tab=online]').click();
      if (code) {
        await p.locator('[data-room-tab=join]').click();
        await p.locator('[name=code]').fill(code);
      }
      await p.locator('[name=name]').fill(name);
      await p.locator('#setup-form button[type=submit]').click();
      await p.locator('.network-code').waitFor();
      if (!code) code = (await p.locator('.network-code').innerText()).trim();
    }
    await h.locator('[data-do=start-room]').click();
    for (const [p, theme] of [
      [h, 'ochre'],
      [g, 'snow']
    ])
      await p.waitForFunction((src) => window.rendered.has(src), expectedPath(theme, 'START_01'));
    const point = await h.evaluate(() => {
      const b = document.querySelector('#board').getBoundingClientRect(),
        m = window.field;
      return [b.x + m.e + 0.5 * m.a, b.y + m.f - 0.5 * m.d];
    });
    await h.mouse.click(...point);
    const bar = h.locator('.tile-tools');
    await bar.locator('[data-do=rotate]').click();
    await bar.locator('[data-do=rotate]').click();
    await bar.locator('[data-do=confirm]').click();
    const spot = h.locator('[data-spot="0,-1/0"]');
    await spot.waitFor();
    assert.equal(await g.locator('.role-token:visible').count(), 0);
    await spot.press('Enter');
    await h.locator('.site-picker [data-role-choice="hut:0"]').press('Enter');
    await bar.locator('[data-do=confirm]').press('Enter');
    for (const [p, theme] of [
      [h, 'ochre'],
      [g, 'snow']
    ]) {
      await p.waitForFunction(
        (src) => window.rendered.has(src),
        '/atelier/tokens/' + theme + '-hut-yellow.svg'
      );
      if (theme === 'snow')
        await p.waitForFunction(() => window.rendered.has('/atelier/overlays/winter-camp.svg'));
      assert.equal(
        await p.evaluate(() => window.rendered.has('/atelier/overlays/winter-camp.svg')),
        theme === 'snow'
      );
    }
    const record = JSON.parse(await fs.readFile(path.join(dir, code + '.json'))).record;
    assert.equal(record.moves.length, 2);
    assert.equal(record.moves[1].id, 'hut:0');
    assert.equal(JSON.stringify(record).includes('ochre'), false);
    assert.equal(JSON.stringify(record).includes('snow'), false);
    await g.reload();
    await g.locator('#saved-area [data-do=room]').click();
    await g.waitForFunction(() => window.rendered.has('/atelier/tokens/snow-hut-yellow.svg'));
  } finally {
    await hctx.close();
    await gctx.close();
  }
});

// Loss of an optional seasonal plate or its anchor table leaves the old renderer and
// the authoritative game available. An early catalog with a matching ID stays independent.
test('missing seasonal art and the earlier catalog cannot mix artworks or discard a save', async (t) => {
  const { browser, base } = await site(t);
  for (const failure of ['anchors', 'plate', 'early']) {
    const c = await browser.newContext({ locale: 'en', serviceWorkers: 'block' });
    try {
      const p = await c.newPage();
      p.setDefaultTimeout(7500);
      if (failure === 'anchors') await p.route('**/atelier/anchors.json', (r) => r.abort('failed'));
      if (failure === 'plate') await p.route('**/atelier/summer/*.svg', (r) => r.abort('failed'));
      const deck = failure === 'early' ? 'ancient-trails' : 'new-horizons';
      const source =
        deck === 'ancient-trails'
          ? JSON.parse(await fs.readFile(new URL('../../Specs/tile_db.json', import.meta.url)))
          : tiles;
      const game = createGame({
        mode: 'hg-classic',
        tiles: source,
        seed: 24,
        players: ['Birch', 'Cedar']
      });
      await p.addInitScript(observe);
      await p.goto(base);
      await p.evaluate(
        ({ record, deck }) => {
          localStorage.setItem('tundra.local.v1', JSON.stringify({ ...record, deck }));
          localStorage.setItem(
            'tundra.preferences.v1',
            JSON.stringify({
              mode: 'hg-classic',
              classicSeason: 'summer',
              skin: 'woodcut',
              earlySkin: 'first-light'
            })
          );
        },
        { record: exportGame(game), deck }
      );
      await p.reload();
      await p.locator('[data-do=resume]').click();
      await p.waitForFunction(
        (s) => window.rendered.has(s),
        deck === 'ancient-trails'
          ? '/classic/first-light/START_01.png'
          : '/classic/woodcut/START_01.png'
      );
      assert.equal(
        await p.evaluate(() => window.rendered.has('/atelier/summer/START_01.svg')),
        false
      );
      const old = await p.evaluate((k) => localStorage.getItem(k), key);
      if (failure === 'early') {
        const panel = await settings(p);
        assert.equal(await panel.locator('[name=pref-look]').count(), 0);
        assert.deepEqual(
          await panel.locator('#pref-skin option').evaluateAll((xs) => xs.map((x) => x.value)),
          ['first-light', 'trail-map']
        );
        await close(p);
      }
      assert.equal(await p.evaluate((k) => localStorage.getItem(k), key), old);
      await p.locator('#turn-panel [data-do=step]').click();
      const confirm = p.locator('.tile-tools [data-do=confirm]');
      for (let i = 0; i < 4 && !(await confirm.isEnabled()); i++)
        await p.locator('.tile-tools [data-do=rotate]').click();
      await confirm.click();
      await p.locator('.tile-tools [data-do=pass-here]').click();
      assert.equal(
        JSON.parse(await p.evaluate((k) => localStorage.getItem(k), key)).moves.length,
        2
      );
    } finally {
      await c.close();
    }
  }
});

// A multi-turn board must actually draw the five matching clan colours and all four roles.
// This is a genuine deterministic match, including its winter-camp awards.
test('a late seasonal board paints the occupied roles of all five clans', async (t) => {
  const { browser, base } = await site(t);
  const names = ['Birch', 'Cedar', 'Alder', 'Ash', 'Elm'];
  let game = createGame({ mode: 'tundra-clans', tiles, seed: 7383, players: names });
  for (let turn = 0; turn < 25; turn++) {
    const places = legalPlacements(game);
    game = applyMove(game, { type: 'place', ...places[turn % places.length] });
    const seen = new Set(game.board.flatMap((tile) => (tile.occupant ? [tile.occupant.role] : [])));
    const actions = legalActions(game).filter((a) => a.role !== 'recall');
    const chosen =
      actions.find((a) => a.role !== 'pass' && !seen.has(a.role)) ||
      actions.find((a) => a.role !== 'pass') ||
      actions[0];
    game = applyMove(game, { type: 'action', id: chosen.id });
  }
  const colours = ['yellow', 'red', 'green', 'blue', 'violet'];
  const pieces = game.board.filter((t) => t.occupant).map((t) => t.occupant);
  assert.equal(new Set(pieces.map((o) => o.player)).size, 5);
  assert.equal(new Set(pieces.map((o) => o.role)).size, 4);
  const c = await browser.newContext({
    locale: 'en',
    viewport: { width: 1280, height: 840 },
    deviceScaleFactor: 2,
    reducedMotion: 'reduce'
  });
  try {
    const p = await c.newPage();
    await configure(p, base, 'tundra-clans', 'aurora', game);
    const expected = pieces.map(
      (o) => '/atelier/tokens/aurora-' + o.role + '-' + colours[o.player] + '.svg'
    );
    await p.waitForFunction((list) => list.every((src) => window.rendered.has(src)), expected);
    assert.ok(await p.evaluate(() => window.rendered.has('/atelier/overlays/winter-camp.svg')));
    const saved = await p.evaluate((k) => localStorage.getItem(k), key);
    await screenshot(p, 'aurora-five-clans');
    await p.locator('[data-do=zoom-in]').click();
    await p.locator('[data-do=fit]').click();
    assert.equal(await p.evaluate((k) => localStorage.getItem(k), key), saved);
  } finally {
    await c.close();
  }
});

// A lake has three independent fishers/huts and two hunters. Its visible circular
// controls must clear the actual printed scoring layers and stay usable at phone size.
test('the seasonal lake keeps all eight role choices reachable above its printed marks', async (t) => {
  const { browser, base } = await site(t);
  const source = JSON.parse(
    await fs.readFile(new URL('../atelier-clues.json', import.meta.url))
  ).families;
  for (const [index, scheme] of schemes.entries()) {
    const c = await browser.newContext({
      locale: index % 2 ? 'ru' : 'en',
      viewport: { width: index === 3 ? 844 : 384, height: index === 3 ? 390 : 768 },
      reducedMotion: 'reduce'
    });
    try {
      const p = await c.newPage(),
        initial = createGame({ mode: 'hg-classic', tiles, seed: 24, players: ['Birch', 'Cedar'] });
      const move = { type: 'place', x: 0, y: -1, rotation: 0 };
      const staged = applyMove(initial, move);
      await configure(p, base, 'hg-classic', scheme, staged);
      await p.waitForFunction(
        (src) => window.rendered.has(src),
        expectedPath(scheme, initial.hand)
      );
      const markers = p.locator('.role-token:visible');
      assert.equal(await markers.count(), 5);
      const snapshot = await p.evaluate((boxes) => {
        const board = document.querySelector('#board').getBoundingClientRect(),
          m = window.field;
        const buttons = [...document.querySelectorAll('.role-token:not([hidden])')];
        let clearance = Infinity;
        for (const pin of buttons) {
          const b = pin.getBoundingClientRect(),
            cx = b.x - board.x + b.width / 2,
            cy = b.y - board.y + b.height / 2;
          for (const [x0, y0, x1, y1] of boxes) {
            const px0 = m.e + m.a * (0.008 + (0.984 * x0) / 256),
              px1 = m.e + m.a * (0.008 + (0.984 * x1) / 256);
            const py0 = m.f + m.d * (-1 + 0.008 + (0.984 * y0) / 256),
              py1 = m.f + m.d * (-1 + 0.008 + (0.984 * y1) / 256);
            clearance = Math.min(
              clearance,
              Math.hypot(Math.max(px0 - cx, 0, cx - px1), Math.max(py0 - cy, 0, cy - py1)) -
                b.width / 2
            );
          }
        }
        return {
          unique: new Set(buttons.map((b) => b.getAttribute('aria-label'))).size,
          minHit: Math.min(...buttons.map((b) => b.getBoundingClientRect().width)),
          clearance
        };
      }, source[scheme][initial.hand]);
      assert.equal(snapshot.unique, 5);
      assert.ok(
        snapshot.minHit >= 44 && snapshot.clearance >= -0.1,
        scheme + JSON.stringify(snapshot)
      );
      const pick = p.locator('[data-spot="0,-1/2"]');
      await pick.press('Enter');
      await p.locator('.site-picker [data-role-choice="fisher:2"]').press('Enter');
      assert.equal(
        JSON.parse(await p.evaluate((k) => localStorage.getItem(k), key)).moves.length,
        1
      );
      await p.locator('.tile-tools [data-do=confirm]').press('Enter');
      assert.equal(
        JSON.parse(await p.evaluate((k) => localStorage.getItem(k), key)).moves[1].id,
        'fisher:2'
      );
    } finally {
      await c.close();
    }
  }
});

// A compact high-density late game previously evicted its visible paintings at
// the 192px tier boundary. All 81 real tiles must settle at adequate resolution;
// the neighboring tier must be reusable when the player zooms back.
test('a late seasonal map settles across the high-density overview boundary', async (t) => {
  const { browser, base } = await site(t);
  let game = createGame({
    mode: 'tundra-clans',
    tiles,
    seed: 7383,
    players: ['Birch', 'Cedar', 'Alder', 'Ash', 'Elm']
  });
  while (game.phase !== 'finished' && game.board.length < 81) {
    const occupied = new Set(game.board.map((tile) => tile.x + ',' + tile.y));
    const distance = (p) =>
      Math.abs(p.x) * 1.25 +
      Math.abs(p.y) * 1.5 -
      2 *
        [
          [1, 0],
          [0, 1],
          [-1, 0],
          [0, -1]
        ].filter(([dx, dy]) => occupied.has(p.x + dx + ',' + (p.y + dy))).length;
    const next = [...legalPlacements(game)].sort((a, b) => distance(a) - distance(b))[0];
    game = applyMove(game, { type: 'place', ...next });
    const options = legalActions(game).filter((a) => a.role !== 'recall');
    game = applyMove(game, {
      type: 'action',
      id: (options.find((a) => a.role !== 'pass') || options[0]).id
    });
  }
  assert.equal(game.board.length, 81);
  const c = await browser.newContext({
    viewport: { width: 1600, height: 1200 },
    deviceScaleFactor: 2,
    reducedMotion: 'reduce'
  });
  try {
    const p = await c.newPage();
    await configure(p, base, 'tundra-clans', 'summer', game);
    await p.waitForFunction(() => window.field?.a > 0);
    const box = await p.locator('#board').boundingBox();
    await p.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
    const record = await p.evaluate((k) => localStorage.getItem(k), key);
    let initial;
    for (const target of [187, 200, 187]) {
      for (let i = 0; i < 8; i++) {
        const side = await p.evaluate(() => window.field.a);
        if (Math.abs(target - side) < 1) break;
        await p.mouse.wheel(0, Math.max(-149, Math.min(149, -Math.log(target / side) / 0.002)));
        await p.waitForFunction((v) => window.field.a !== v, side);
      }
      await p.waitForFunction(
        (target) => {
          const current = [...window.rendered].filter(([url]) =>
            url.startsWith('/atelier/summer/')
          );
          return (
            Math.abs(target - window.field.a) < 1 &&
            current.length === 81 &&
            current.every(([, data]) => data.width >= window.field.a)
          );
        },
        target,
        { timeout: 15000 }
      );
      const stats = await p.evaluate(() => {
        return [...window.rendered]
          .filter(([url]) => url.startsWith('/atelier/summer/'))
          .map(([url, surface]) => {
            const key = url + '@' + surface.width;
            return [key, window.plateDecodes.get(key)];
          })
          .sort();
      });
      assert.equal(stats.length, 81);
      assert.ok(stats.every(([, count]) => count === 1));
      if (!initial) initial = stats;
      else if (target === 187) assert.deepEqual(stats, initial);
    }
    assert.equal(await p.evaluate((k) => localStorage.getItem(k), key), record);
  } finally {
    await c.close();
  }
});
