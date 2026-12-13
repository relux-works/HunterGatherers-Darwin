import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { once } from 'node:events';
import { chromium } from 'playwright';
import { createRoomServer } from './server.mjs';
import { countLabel, preferredLanguage, setLanguage, t } from '../locale.js';
import { messages } from '../messages.js';

// A chosen square is preserved at the player's angle even when the edges need rotation.
async function fitSelectedTile(page) {
  const confirm = page.locator('.tile-tools [data-do=confirm]');
  await confirm.waitFor();
  for (let quarter = 0; quarter < 4 && !(await confirm.isEnabled()); quarter++)
    await page.locator('.tile-tools [data-do=rotate]').press('Enter');
  assert.equal(await confirm.isEnabled(), true);
  return confirm;
}

test('language negotiation and count labels follow player preferences and Russian plural forms', () => {
  assert.equal(preferredLanguage(['de-DE', 'ru-RU', 'en-US']), 'ru');
  assert.equal(preferredLanguage(['fr-CA']), 'en');
  setLanguage('en', ['ru']);
  assert.equal(t('guide.title'), 'Field guide');
  assert.equal(countLabel(1, 'tiles'), '1 tile');
  setLanguage('ru', ['en']);
  assert.deepEqual(
    [1, 2, 5, 21].map((n) => countLabel(n, 'tiles')),
    ['1 тайл', '2 тайла', '5 тайлов', '21 тайл']
  );
  assert.throws(() => t('missing.key'), /Missing translation/);
  for (const [key, pair] of Object.entries(messages)) {
    assert.equal(pair.length, 2, key);
    assert.ok(
      pair.every((value) => typeof value === 'string' && value.trim()),
      key
    );
  }
  setLanguage('en');
});

// Exercise the built site, including a persisted language change and a cross-language room.
test(
  'players can start, restore and share the same board in either language',
  { timeout: 100000 },
  async () => {
    const dist = process.env.TUNDRA_TEST_DIST;
    if (!dist) throw Error('Provide the built directory in TUNDRA_TEST_DIST');
    const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-locale-'));
    const server = createRoomServer({ dist, dataDir: rooms, pollMs: 80 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const base = 'http://127.0.0.1:' + server.address().port + '/';
    let browser;
    try {
      browser = await chromium.launch();
      const english = await browser.newContext({
        locale: 'en-GB',
        viewport: { width: 360, height: 800 },
        isMobile: true,
        hasTouch: true
      });
      const russian = await browser.newContext({
        locale: 'ru-RU',
        viewport: { width: 1280, height: 850 }
      });
      const en = await english.newPage(),
        ru = await russian.newPage();
      const errors = [];
      for (const page of [en, ru]) page.on('pageerror', (err) => errors.push(String(err)));
      // Unsupported engines get instructions before loading modules or exposing game buttons.
      for (const lang of ['ru', 'en']) {
        const old = await browser.newContext({ locale: lang });
        await old.addInitScript(() => {
          HTMLDialogElement.prototype.showModal = undefined;
        });
        const oldPage = await old.newPage();
        let started = false;
        oldPage.on('request', (request) => {
          if (new URL(request.url()).pathname === '/app.js') started = true;
        });
        await oldPage.goto(base);
        await oldPage.locator('html[data-runtime=unavailable]').waitFor();
        assert.ok(
          await oldPage.locator('#runtime-message [data-language="' + lang + '"]').isVisible()
        );
        assert.equal(await oldPage.locator('#home-screen [data-do=setup]').isVisible(), false);
        assert.equal(started, false);
        await old.close();
      }
      await Promise.all([en.goto(base), ru.goto(base)]);
      await en.getByRole('button', { name: 'Start game', exact: true }).waitFor();
      await ru.getByRole('button', { name: 'Начать партию', exact: true }).waitFor();
      const button = (p, action) => p.locator('[data-do="' + action + '"]:visible').last();
      // Font notices stay inside the app's local navigation boundary and display
      // the entire bundled license verbatim, including newlines.
      for (const [page, action, file] of [
        [en, 'font-inter', 'inter-OFL.txt'],
        [ru, 'font-cormorant', 'cormorantgaramond-OFL.txt']
      ]) {
        const originalViewport = page.viewportSize();
        await page.setViewportSize({ width: 320, height: 680 });
        await button(page, 'credits').click();
        const creators =
          page === en
            ? 'Game by Ivan Oparin and Alesia Cherniavskaia.'
            : 'Авторы игры — Ivan Oparin и Alesia Cherniavskaia.';
        assert.equal(
          await page.locator('#panel-content strong').filter({ hasText: creators }).isVisible(),
          true
        );
        assert.ok(
          await page
            .locator('#panel-content strong')
            .filter({ hasText: creators })
            .evaluate((line) => {
              const box = line.getBoundingClientRect();
              return box.left >= 0 && box.right <= innerWidth + 1;
            })
        );
        await page.setViewportSize(originalViewport);
        await button(page, action).click();
        const notice = await fs.readFile(path.join(dist, 'visuals/fonts', file), 'utf8');
        await page.waitForFunction(
          (text) => document.querySelector('#font-notice')?.textContent === text,
          notice
        );
        await button(page, 'credits').click();
        await button(page, 'close').click();
      }
      for (const [p, language, title] of [
        [en, 'en', 'Field guide'],
        [ru, 'ru', 'Полевой справочник']
      ]) {
        assert.equal(await p.locator('html').getAttribute('lang'), language);
        assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
        await button(p, 'guide').click();
        assert.equal(await p.locator('#panel-title').textContent(), title);
        await button(p, 'close').click();
      }
      await button(en, 'settings').click();
      await en.locator('#pref-language').selectOption('ru');
      assert.equal(await en.locator('#panel-title').textContent(), 'Настройки');
      await en.reload();
      await en.getByRole('button', { name: 'Начать партию', exact: true }).waitFor();
      await button(en, 'settings').click();
      await en.locator('#pref-language').selectOption('en');
      await button(en, 'close').click();
      await button(en, 'setup').click();
      await en.locator('[name=p0]').fill('My clan');
      await en.locator('#setup-form button[type=submit]').click();
      await en.locator('#turn-panel').waitFor();
      assert.match(await en.locator('#game-screen').innerText(), /My clan/);
      await en.reload();
      await button(en, 'resume').click();
      assert.match(await en.locator('#game-screen').innerText(), /My clan/);
      await button(en, 'home').click();

      // A real host and guest use different interface languages and share one authoritative room.
      await button(en, 'setup').click();
      await en.locator('[data-setup-tab=online]').click();
      await en.locator('[name=name]').fill('Heron');
      await en.locator('#setup-form button[type=submit]').click();
      const code = await en.locator('.network-code').innerText();
      // A lost departure request keeps the original host seat usable for a retry or game.
      await en.route('**/api/v1/rooms/*/leave', (route) => route.abort(), { times: 1 });
      await button(en, 'leave-room').click();
      await button(en, 'confirm-leave').click();
      await en.locator('.network-code').waitFor();
      assert.equal(await en.locator('.network-code').innerText(), code);

      // A first failed storage write leaves the guest memory-only. A later one
      // preserves the host's older checkpoint. Both states must stay visible.
      for (const page of [en, ru]) {
        await page.evaluate(() => {
          const original = Storage.prototype.setItem;
          Storage.prototype.setItem = function (key, value) {
            if (this === localStorage && String(key).startsWith('tundra.room.v1'))
              throw new DOMException('Full', 'QuotaExceededError');
            return original.call(this, key, value);
          };
        });
      }
      await button(ru, 'setup').click();
      await ru.locator('[data-setup-tab=online]').click();
      await ru.locator('[data-room-tab=join]').click();
      await ru.locator('[name=name]').fill('Сова');
      await ru.locator('[name=code]').fill(code);
      await ru.locator('#setup-form button[type=submit]').click();
      await ru.getByRole('heading', { name: 'Игровая комната' }).waitFor();
      await ru.locator('[data-room-persistence=memory]').waitFor();
      await en.locator('[data-room-persistence=checkpoint]').waitFor();
      await en.getByText('Сова', { exact: false }).first().waitFor();
      await button(en, 'start-room').click();
      await Promise.all([en.locator('#board').waitFor(), ru.locator('#board').waitFor()]);
      assert.match(await ru.locator('#connection-state').innerText(), /только в памяти/);
      assert.match(
        await en.locator('#connection-state').innerText(),
        /offline copy of the board is older/
      );
      assert.match(await ru.locator('#game-screen').innerText(), /Сова/);
      assert.match(await en.locator('#game-screen').innerText(), /Heron/);
      // A real remote turn lands while the Russian guest is typing. Updating the board must
      // keep the composer focused and preserve its unsent message.
      await ru.locator('[data-table-open]:visible').first().press('Enter');
      const draft = ru.locator('#table-message');
      await draft.fill('Черновик у костра');
      assert.equal(await ru.locator('#board').getAttribute('data-i18n-aria-label'), 'board.browse');
      const previousPhase = await ru.locator('#board-caption').textContent();
      await button(en, 'step').press('Enter');
      await (await fitSelectedTile(en)).press('Enter');
      await ru.waitForFunction(old => document.querySelector('#board-caption')?.textContent !== old, previousPhase);
      assert.equal(await draft.evaluate(el => el === document.activeElement), true);
      assert.equal(await draft.inputValue(), 'Черновик у костра');

      // Real confirmed messages arrive once in the live region. The navigable list keeps
      // its complete history, including after switching tabs, without announcing it again.
      await en.locator('[data-table-open]:visible').first().press('Enter');
      const live = ru.getByRole('log', { name: 'Разговор' });
      const transcript = ru.locator('.talk-log');
      assert.equal(await live.textContent(), '');
      assert.equal(await transcript.getAttribute('role'), 'list');
      await live.evaluate(node => {
        window.spokenAdditions = [];
        new MutationObserver(records => {
          for (const change of records) {
            for (const row of change.addedNodes) window.spokenAdditions.push(row.textContent);
          }
        }).observe(node, { childList: true });
      });
      const composer = en.locator('#table-message');
      const send = en.locator('[data-talk=send]');
      const enabledSend = en.locator('[data-talk=send]:enabled');
      const first = 'Across the ford', second = 'Beside the pine';
      const firstAck = Promise.withResolvers();
      const posts = [];
      const chatRoute = '**/api/v1/rooms/*/chat';
      // Commit the first POST normally, but hold its response at the sender. The guest's
      // confirmed transcript can therefore advance while the host still guards a duplicate send.
      const holdFirstAck = async route => {
        if (route.request().method() !== 'POST') return route.continue();
        const text = route.request().postDataJSON().text;
        posts.push(text);
        if (text !== first) return route.continue();
        const response = await route.fetch();
        await firstAck.promise;
        await route.fulfill({ response });
      };
      const delivered = async text => {
        await transcript.getByRole('listitem').filter({ hasText: text }).waitFor();
        await ru.waitForFunction(value => window.spokenAdditions.some(line => line.includes(value)), text);
        assert.equal(await draft.evaluate(el => el === document.activeElement), true);
      };
      await en.route(chatRoute, holdFirstAck);
      try {
        await composer.fill(first);
        await enabledSend.press('Enter');
        await delivered(first);
        assert.equal(await send.isDisabled(), true);
        await composer.fill(second);
        await composer.press('Enter');
        assert.deepEqual(posts, [first]);

        firstAck.resolve();
        await enabledSend.waitFor();
        assert.equal(await composer.inputValue(), second);
        await enabledSend.press('Enter');
        await delivered(second);
        assert.deepEqual(posts, [first, second]);
      } finally {
        firstAck.resolve();
        await en.unroute(chatRoute, holdFirstAck);
      }
      assert.equal(await transcript.getByRole('listitem').count(), 2);
      assert.deepEqual(await ru.evaluate(() => window.spokenAdditions), ['Heron · Across the ford', 'Heron · Beside the pine']);
      // Hiding the last speaker removes their words from both accessibility surfaces
      // at the same confirmed head. Showing them again restores history silently.
      await ru.locator('.talk-options summary').press('Enter');
      const hideSpeaker = ru.locator('.talk-options [data-hide-member]').first();
      await hideSpeaker.press('Enter');
      assert.equal(await hideSpeaker.getAttribute('aria-pressed'), 'true');
      assert.equal(await transcript.getByRole('listitem').count(), 0);
      assert.equal(await live.textContent(), '');
      await hideSpeaker.press('Enter');
      assert.equal(await hideSpeaker.getAttribute('aria-pressed'), 'false');
      assert.equal(await transcript.getByRole('listitem').count(), 2);
      assert.equal(await live.textContent(), '');
      assert.equal(await ru.evaluate(() => window.spokenAdditions.length), 2);
      await ru.getByRole('tab', { name: 'Разговор' }).press('ArrowRight');
      await en.locator('#table-message').fill('While you were listening');
      await enabledSend.press('Enter');
      await transcript.locator('li').filter({ hasText: 'While you were listening' }).waitFor({ state: 'attached' });
      await ru.locator('[data-talk=voice]').press('ArrowLeft');
      assert.equal(await transcript.getByRole('listitem').count(), 3);
      assert.equal(await live.textContent(), '');
      assert.equal(await ru.evaluate(() => window.spokenAdditions.length), 2);
      await en.keyboard.press('Escape');
      await ru.keyboard.press('Escape');

      await button(en, 'game-menu').click();
      // Returning to camp during a match preserves the only credential for this seat.
      assert.equal(await en.locator('#panel [data-do=leave-room]').count(), 0);
      await button(en, 'home').click();
      await button(en, 'room').click();
      await en.locator('#board').waitFor();
      // Local detachment requires its own confirmation, keeps the hotseat save
      // and the other player's board, and permits joining or creating another room.
      const originalSave = await en.evaluate(() => localStorage.getItem('tundra.local.v1'));
      await button(en, 'game-menu').click();
      await en.locator('[data-room-recovery] summary').click();
      await button(en, 'forget-room').click();
      assert.match(
        await en.locator('#panel-content').innerText(),
        /other clans may be unable to finish/
      );
      await button(en, 'confirm-forget-room').click();
      assert.equal(await en.evaluate(() => localStorage.getItem('tundra.local.v1')), originalSave);
      assert.equal(await en.locator('#saved-area [data-do=room]').count(), 0);
      assert.ok(await ru.locator('#board').isVisible());
      await button(en, 'setup').click();
      await en.locator('[data-setup-tab=online]').click();
      assert.ok(await en.locator('#setup-form [name=name]').isVisible());
      await button(en, 'close').click();
      // Restore a legal archived position, complete its last turn through the interface,
      // and inspect final scoring in the player's own language on both viewport widths.
      for (const [page, language] of [
        [en, 'en'],
        [ru, 'ru']
      ]) {
        await page.evaluate(async () => {
          const { createGame, exportGame, legalPlacements, applyMove } = await import(
            './engine/index.js'
          );
          const tiles = await (await fetch('./data/tiles.json')).json();
          let game = createGame({ mode: 'hg-classic', players: ['Elm', 'Ash'], seed: 42, tiles });
          let before;
          while (game.phase !== 'finished') {
            const position = legalPlacements(game)[0];
            const placed = applyMove(game, { type: 'place', ...position });
            before = placed;
            game = applyMove(placed, { type: 'action', id: 'pass' });
          }
          localStorage.setItem(
            'tundra.local.v1',
            JSON.stringify({ ...exportGame(before), deck: 'new-horizons' })
          );
        });
        await page.goto(base);
        await button(page, 'resume').click();
        const pass = page.getByRole('button', {
          name: language === 'en' ? 'Leave tile empty' : 'Без фигуры',
          exact: false
        });
        await pass.click();
        await button(page, 'confirm').click();
        await page.locator('.result-title').waitFor();
        const standings = page.locator('.standings');
        assert.deepEqual(await standings.locator('thead th').allTextContents(),
          language === 'en' ? ['Rank', 'Clan', 'Points'] : ['Место', 'Клан', 'Очки']);
        assert.deepEqual(await standings.locator('tbody tr').evaluateAll(rows =>
          rows.map(row => [...row.cells].map(cell => cell.textContent))),
          [['1', 'Elm', '0'], ['1', 'Ash', '0']]);
        assert.ok(
          await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1)
        );
      }
      assert.deepEqual(errors, []);
    } finally {
      await browser?.close();
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
      await fs.rm(rooms, { recursive: true, force: true });
    }
  }
);

// Keyboard-only players keep a usable target at screen and phase boundaries in both languages.
// The second tab's turn update must leave an unrelated camera control focused.
test('keyboard turns preserve focus across screens, role selection and a background save', { timeout: 60000 }, async () => {
  const dist = process.env.TUNDRA_TEST_DIST;
  assert.ok(dist, 'Provide the built directory in TUNDRA_TEST_DIST');
  const rooms = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-keyboard-'));
  const server = createRoomServer({ dist, dataDir: rooms, pollMs: 100 });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port + '/';
  let browser;
  try {
    browser = await chromium.launch();
    for (const [locale, clans] of [['en-GB', 'Clans'], ['ru-RU', 'Кланы']]) {
      const context = await browser.newContext({ locale, forcedColors: 'active' });
      try {
        const first = await context.newPage();
        await first.goto(base);
        await first.locator('#home-screen [data-do=setup]').press('Enter');
        await first.locator('#setup-form button[type=submit]').press('Enter');
        await first.locator('#board').waitFor();
        assert.equal(await first.locator('#board').evaluate(el => el === document.activeElement), true);
        assert.equal(await first.getByRole('heading', { name: clans, level: 2 }).count(), 1);
        const other = await context.newPage();
        await other.goto(base);
        await other.locator('[data-do=resume]').press('Enter');
        const zoom = other.locator('[data-do=zoom-in]');
        await zoom.focus();
        const hand = other.locator('#hand');
        await hand.waitFor();
        await first.keyboard.press('ArrowRight');
        await (await fitSelectedTile(first)).press('Enter');
        const pass = first.locator('[data-action=pass]');
        await pass.waitFor();
        assert.equal(await first.locator('#board').getAttribute('data-i18n-aria-label'), 'board.chooseRole');
        assert.equal(await first.locator('#turn-panel :focus').count(), 1);
        await other.waitForFunction(() => !document.querySelector('#hand'));
        assert.equal(await zoom.evaluate(el => el === document.activeElement), true);
        await pass.press('Space');
        assert.equal(await pass.getAttribute('aria-pressed'), 'true');
        assert.equal(await pass.evaluate(el => {
          const palette = document.createElement('span');
          palette.style.cssText = 'forced-color-adjust:none;background:Highlight;color:HighlightText';
          el.append(palette);
          const selected = getComputedStyle(el);
          const correct = selected.backgroundColor === getComputedStyle(palette).backgroundColor
            && selected.color === getComputedStyle(palette).color;
          palette.remove();
          return correct;
        }), true);
        await first.locator('.tile-tools [data-do=confirm]').press('Enter');
        await first.locator('[data-do=step]').waitFor();
        assert.equal(await first.locator('[data-do=step]').evaluate(el => el === document.activeElement), true);
        await first.locator('[data-do=game-menu]').press('Enter');
        await first.locator('#panel [data-do=home]').press('Enter');
        await first.locator('[data-do=resume]').waitFor();
        assert.equal(await first.locator('[data-do=resume]').evaluate(el => el === document.activeElement), true);
        await first.keyboard.press('Enter');
        await first.locator('#board').waitFor();
        assert.equal(await first.locator('#board').evaluate(el => el === document.activeElement), true);
      } finally {
        await context.close();
      }
    }
  } finally {
    await browser?.close();
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    await fs.rm(rooms, { recursive: true, force: true });
  }
});
