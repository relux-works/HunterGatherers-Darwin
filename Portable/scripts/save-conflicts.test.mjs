import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { chromium, firefox, webkit } from 'playwright';
import { createRoomServer } from './server.mjs';

const key = 'tundra.local.v1';
const original = await fs.readFile(
  new URL('../android/app/src/test/resources/archive-0.1.0.json', import.meta.url),
  'utf8'
);
const repaired = original.replace('"Cedar"', '"North Star"');

async function site(t) {
  const dist = process.env.TUNDRA_TEST_DIST;
  assert.ok(dist);
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-save-consent-'));
  const server = createRoomServer({ dist, dataDir: dir });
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
  return { browser, base: 'http://127.0.0.1:' + server.address().port + '/' };
}
async function twoTabs(browser, base, saved, delay) {
  const ctx = await browser.newContext({ locale: 'en-GB', serviceWorkers: 'block' }),
    a = await ctx.newPage(),
    b = await ctx.newPage();
  await b.goto(base);
  await b.evaluate(({ key, saved }) => localStorage.setItem(key, saved), { key, saved });
  if (delay)
    await a.addInitScript(
      (k) =>
        window.addEventListener(
          'storage',
          (e) => {
            if (e.key === k || e.key === null) e.stopImmediatePropagation();
          },
          true
        ),
      key
    );
  await a.goto(base);
  return { ctx, a, b };
}
async function prompt(page, operation) {
  if (operation === 'delete') {
    await page.locator('#saved-area [data-do=forget]').click();
    return page.locator('#panel [data-do=confirm-forget]');
  }
  await page.locator('#saved-area [data-do=resume]').waitFor();
  await page.locator('#home-screen [data-do=setup]').click();
  await page.locator('#setup-form button[type=submit]').click();
  return page.locator('#panel [data-do=replace-local]');
}
async function stage(page) {
  await page.locator('#board').press('ArrowRight');
  const confirm = page.locator('.tile-tools [data-do=confirm]');
  await confirm.waitFor();
  for (let turn = 0; turn < 4 && !(await confirm.isEnabled()); turn++)
    await page.locator('.tile-tools [data-do=rotate]').click();
  assert.ok(await confirm.isEnabled());
  return confirm;
}

// Delivered storage events discard obsolete confirmations immediately. If an event has
// not reached the old page, the real commit handler reads the newer bytes before writing.
test('a stale delete or replacement cannot consume a repaired match from another tab', async (t) => {
  const { browser, base } = await site(t);
  for (const operation of ['delete', 'replace'])
    for (const delay of [false, true]) {
      const { ctx, a, b } = await twoTabs(
        browser,
        base,
        operation === 'delete' ? 'broken' : original,
        delay
      );
      const confirm = await prompt(a, operation);
      await confirm.waitFor();
      await b.evaluate(({ key, repaired }) => localStorage.setItem(key, repaired), {
        key,
        repaired
      });
      await a.waitForFunction(({ key, repaired }) => localStorage.getItem(key) === repaired, {
        key,
        repaired
      });
      if (delay) {
        assert.equal(await confirm.isVisible(), true);
        await confirm.click();
      }
      await confirm.waitFor({ state: 'hidden' });
      const resume = a.locator('#saved-area [data-do=resume]');
      await resume.waitFor();
      assert.equal(await a.locator('#saved-area [data-do=forget]').count(), 0);
      assert.match(await a.locator('#notice[role=status]').textContent(), /changed in another tab/);
      assert.equal(await a.evaluate((k) => localStorage.getItem(k), key), repaired);
      await resume.click();
      assert.match(await a.locator('#turn-panel').innerText(), /North Star/);
      assert.equal(await b.evaluate((k) => localStorage.getItem(k), key), repaired);
      await ctx.close();
    }
});

// An unchanged damaged record can be deliberately deleted, an unchanged existing game
// can be deliberately replaced, and a pending placement never resurrects a removed record.
test('intentional save changes still work and deleted snapshots cannot be revived by a staged turn', async (t) => {
  const { browser, base } = await site(t);
  for (const operation of ['delete', 'replace']) {
    const { ctx, a, b } = await twoTabs(
      browser,
      base,
      operation === 'delete' ? 'broken' : original,
      false
    );
    const confirm = await prompt(a, operation);
    await confirm.click();
    if (operation === 'delete') {
      await a.locator('#panel').waitFor({ state: 'hidden' });
      assert.equal(await b.evaluate((k) => localStorage.getItem(k), key), null);
    } else {
      await a.locator('#board').waitFor();
      const next = await b.evaluate((k) => JSON.parse(localStorage.getItem(k)), key);
      assert.notEqual(next.seed, JSON.parse(original).seed);
      assert.deepEqual(next.moves, []);
    }
    await ctx.close();
  }
  for (const delay of [false, true]) {
    const { ctx, a, b } = await twoTabs(browser, base, original, delay);
    await a.locator('[data-do=resume]').click();
    const confirm = await stage(a);
    await b.evaluate((k) => localStorage.removeItem(k), key);
    await a.waitForFunction((k) => localStorage.getItem(k) === null, key);
    if (delay) await confirm.click();
    await a.locator('#board').waitFor({ state: 'detached' });
    assert.equal(await b.evaluate((k) => localStorage.getItem(k), key), null);
    assert.equal(await a.locator('#saved-area [data-do=resume]').count(), 0);
    await ctx.close();
  }
});

// A player can still progress and resume an in-memory match when browser storage is
// unavailable. A failed read must never authorize a blind write over unknown bytes.
test('unavailable storage preserves local in-memory play and avoids unintended writes', async (t) => {
  const { browser, base } = await site(t);
  for (const failure of ['read', 'write']) {
    const ctx = await browser.newContext({ locale: 'en-GB', serviceWorkers: 'block' });
    await ctx.addInitScript(
      ({ key, failure }) => {
        const get = Storage.prototype.getItem,
          set = Storage.prototype.setItem;
        window.attempts = 0;
        Storage.prototype.getItem = function (k) {
          if (this === localStorage && k === key && failure === 'read')
            throw new DOMException('Unavailable', 'SecurityError');
          return get.call(this, k);
        };
        Storage.prototype.setItem = function (k, v) {
          if (this === localStorage && k === key) {
            window.attempts++;
            if (failure === 'write') throw new DOMException('Full', 'QuotaExceededError');
          }
          return set.call(this, k, v);
        };
      },
      { key, failure }
    );
    const p = await ctx.newPage();
    await p.goto(base);
    await p.locator('#home-screen [data-do=setup]').click();
    await p.locator('#setup-form button[type=submit]').click();
    await (await stage(p)).click();
    await p.locator('.tile-tools [data-do=pass-here]').click();
    await p.locator('.game-return').click();
    await p.locator('[data-do=resume]').click();
    assert.match(await p.locator('#turn-panel').innerText(), /Willow/);
    const count = await p.evaluate(() => window.attempts);
    if (failure === 'read') assert.equal(count, 0);
    else assert.ok(count >= 3);
    await ctx.close();
  }
});
