import assert from 'node:assert/strict';
import test from 'node:test';
import { activateSyntheticPage, launchOptions } from './voice-browser.mjs';

const url = 'http://127.0.0.1:8123/source';

function fixture(destination = url) {
  const calls = [], steps = [];
  let intercept;
  const start = {
    async waitFor(options) { calls.push(['ready', options]); },
    async click(options) { calls.push(['click', options]); }
  };
  const page = {
    async goto(target, options) { calls.push(['goto', target, options]); return { ok: () => true }; },
    url: () => destination,
    locator(selector) { calls.push(['locator', selector]); return start; }
  };
  const context = {
    async route(_, handler) { intercept = handler; },
    async newPage() { return page; }
  };
  const browser = { async newContext(options) { calls.push(['context', options]); return context; } };
  const run = () => activateSyntheticPage(browser, url, (s) => steps.push(s));
  const allowed = async (target) => intercept({
    request: () => ({ url: () => target }),
    continue: () => true, abort: () => false
  });
  return { calls, steps, run, allowed };
}

// A clean native runner selects the installed headless shell and enables Chromium's sandbox.
test('macOS uses its pinned sandboxed launch without an executable override', () => {
  const options = launchOptions('', 'darwin');
  assert.equal(options.chromiumSandbox, true);
  assert.equal(options.headless, true);
  assert.equal(options.timeout, 55_000);
  assert.equal(options.executablePath, undefined);
  assert.equal(options.channel, undefined);
  assert.throws(() => launchOptions('/private/test', 'darwin'), { message: 'browser-launch' });
});

// Refuse foreign pages prior to creating a browser context; refuse a redirected target before activation.
test('only the exact private page can receive a click', async () => {
  for (const target of ['https://example.invalid/source', 'http://localhost:8123/source',
    'http://127.0.0.1:8123/other', url + '?x', url + '#x',
    'http://person@127.0.0.1:8123/source'])
    await assert.rejects(activateSyntheticPage({}, target, () => {}), { message: 'navigation' });
  const shifted = fixture('http://127.0.0.1:8123/other');
  await assert.rejects(shifted.run(), { message: 'navigation' });
  assert.equal(shifted.calls.some(([op]) => op === 'click'), false);
});

// The actual page's armed button is clicked once. The empty context cannot download files,
// run service workers, or make HTTP requests to a different machine.
test('ordinary Playwright navigation uses the armed button and loopback requests only', async () => {
  const f = fixture();
  await f.run();
  assert.deepEqual(f.steps, ['browser-context', 'navigation', 'page-module', 'activation']);
  assert.deepEqual(f.calls[0], ['context', { permissions: [], acceptDownloads: false, serviceWorkers: 'block' }]);
  assert.deepEqual(f.calls[1], ['goto', url, { waitUntil: 'domcontentloaded', timeout: 15_000 }]);
  assert.deepEqual(f.calls.slice(2).map(([op]) => op), ['locator', 'ready', 'click']);
  assert.equal(f.calls[2][1], '#start[data-ready]');
  assert.equal(await f.allowed('http://127.0.0.1:8720/api/v1/rooms'), true);
  assert.equal(await f.allowed('http://192.0.2.1:8720/api/v1/rooms'), false);
});
