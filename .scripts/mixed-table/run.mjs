import fs from 'node:fs/promises';
import path from 'node:path';
import { once } from 'node:events';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { createRoomServer } from '../../Portable/scripts/server.mjs';
import { restoreGame } from '../../Portable/engine/index.js';
import { Children, CheckFailure } from './processes.mjs';
import { Device, passedInstrumentation, serialArgument } from './device.mjs';

const script = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(script, '../..');
const portable = path.join(root, 'Portable');

function check(condition, message) {
  if (!condition) throw new CheckFailure(message);
}

export function verifyMatch(record, tiles, chat) {
  const match = restoreGame(record, tiles);
  check(
    match.players.map((p) => p.name).join('|') === 'Web Pine|Android Birch|Swift Snow',
    'Unexpected seat order'
  );
  check(
    match.board.length === 4 && match.moves.length === 6 && match.phase === 'place',
    'Expected three completed turns'
  );
  check(
    match.current === 0 || (match.current === 2 && match.bonus),
    'Unexpected player after the third turn'
  );
  check(
    match.moves.every((m, i) =>
      i % 2 === 0 ? m.type === 'place' : m.type === 'action' && m.id === 'pass'
    ),
    'Expected alternating placements and passes'
  );
  const android = chat.find((m) => m.text === 'Greetings from Android');
  const web = chat.find((m) => m.text === 'Greetings from browser');
  const replies = chat.filter((m) => m.text === 'Greetings from Swift');
  const pins = chat.filter((m) => m.text === 'Swift marker');
  check(
    android?.name === 'Android Birch' &&
      web?.name === 'Web Pine' &&
      replies.length === 1 &&
      replies[0].name === 'Swift Snow' &&
      replies[0].replyTo === android.seq &&
      new Set([android.memberId, web.memberId, replies[0].memberId]).size === 3,
    'Expected three distinct authors and one idempotent contextual reply'
  );
  const last = match.board.at(-1),
    pin = pins[0];
  check(
    pins.length === 1 &&
      pin.type === 'pin' &&
      pin.memberId === replies[0].memberId &&
      pin.x === last.x &&
      pin.y === last.y,
    'The Swift pin must identify its committed tile'
  );
  return {
    players: 3,
    tiles: match.board.length,
    moves: match.moves.length,
    chatAuthors: 3,
    replies: 1,
    pins: 1
  };
}

async function environment(privateRoot) {
  const env = { PATH: process.env.PATH || '/usr/bin:/bin', LANG: 'en_US.UTF-8' };
  for (const name of [
    'DEVELOPER_DIR',
    'TOOLCHAINS',
    'SDKROOT',
    'LD_LIBRARY_PATH',
    'DYLD_LIBRARY_PATH',
    'PLAYWRIGHT_BROWSERS_PATH',
    'PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS',
    'LIBGL_ALWAYS_SOFTWARE',
    'EGL_PLATFORM',
    'LIBGL_DRIVERS_PATH',
    '__EGL_VENDOR_LIBRARY_DIRS',
    'GST_PLUGIN_PATH',
    'DISPLAY',
    'WAYLAND_DISPLAY',
    'XDG_RUNTIME_DIR'
  ]) {
    if (process.env[name]) env[name] = process.env[name];
  }
  for (const [key, folder] of Object.entries({
    HOME: 'home',
    USERPROFILE: 'home',
    TMPDIR: 'tmp',
    TMP: 'tmp',
    TEMP: 'tmp',
    XDG_CONFIG_HOME: 'config',
    XDG_CACHE_HOME: 'cache'
  })) {
    env[key] = path.join(privateRoot, folder);
    await fs.mkdir(env[key], { recursive: true, mode: 0o700 });
  }
  return env;
}

export async function run(serial) {
  const dir = path.join(root, '.temp', 'mixed-table');
  await fs.mkdir(dir, { recursive: true });
  const report = await fs.mkdtemp(path.join(dir, 'run-'));
  const privateRoot = path.join(report, 'private');
  await fs.mkdir(privateRoot, { mode: 0o700 });
  const options = { cwd: privateRoot, env: await environment(privateRoot) };
  const children = new Children();
  let browser, server, device, failed, aborted, result;
  let stage = 'select device',
    abortWait;
  const interrupted = new Promise((_, reject) => {
    abortWait = reject;
  });
  interrupted.catch(() => {});
  const abort = (reason) => {
    if (aborted) return;
    aborted = reason;
    abortWait(reason);
    for (const handle of children.active) if (handle.interruptible) handle.stop();
    browser?.close().catch(() => {});
  };
  const interrupt = () => abort(new CheckFailure('Mixed-table check interrupted'));
  process.once('SIGINT', interrupt);
  process.once('SIGTERM', interrupt);
  const overall = setTimeout(() => abort(new CheckFailure('Mixed-table check timed out')), 420_000);
  const active = () => {
    if (aborted) throw aborted;
  };
  const guard = (handle, label, validate) =>
    handle.done.then((out) => {
      if (!validate(out)) {
        const error = new CheckFailure(label + ' did not pass');
        abort(error);
        throw error;
      }
    });
  const button = (page, selector) =>
    page
      .locator(selector + ':visible')
      .first()
      .click();

  try {
    console.log('Mixed-table evidence:', report);
    device = await Device.select(serial, children, options, process.env);
    await device.lock();
    const lease = device.lease;
    lease.done
      .then(() => {
        if (device.lease === lease)
          abort(new CheckFailure('Lost the selected device coordination lock'));
      })
      .catch(() => abort(new CheckFailure('Device coordination failed')));
    await device.preflight();
    active();
    const require = createRequire(path.join(portable, 'package.json'));
    let chromium;
    try {
      ({ chromium } = require('playwright'));
    } catch {
      throw new CheckFailure(
        'Install Portable npm dependencies and the Playwright Chromium browser first'
      );
    }
    stage = 'build test clients';
    const dist = path.join(privateRoot, 'public'),
      dataDir = path.join(privateRoot, 'rooms');
    const swiftArgs = [
      'build',
      '-j',
      '2',
      '-c',
      'release',
      '--package-path',
      script,
      '--scratch-path',
      path.join(privateRoot, 'swift-build')
    ];
    await Promise.all([
      children.run(process.execPath, [path.join(portable, 'scripts/build.mjs'), dist], {
        ...options,
        label: 'Build current web assets',
        timeout: 90_000
      }),
      children.run('swift', [...swiftArgs, '--product', 'Seat'], {
        ...options,
        label: 'Build Swift 6 test seat',
        timeout: 180_000
      })
    ]);
    const bin = await children.run('swift', [...swiftArgs, '--show-bin-path'], {
      ...options,
      label: 'Locate Swift test seat'
    });
    active();
    stage = 'start isolated room and device reverse';
    server = createRoomServer({ dist, dataDir, media: null, pollMs: 900 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const hostPort = server.address().port,
      origin = 'http://127.0.0.1:' + hostPort + '/';
    const endpoint = await device.acquire(hostPort);
    active();
    stage = 'launch browser host';
    browser = await chromium.launch({ env: options.env });
    active();
    const page = await browser.newPage({ locale: 'en', viewport: { width: 1280, height: 840 } });
    page.setDefaultTimeout(200_000);
    page.on('pageerror', () => abort(new CheckFailure('Browser application reported an error')));
    await page.goto(origin);
    await button(page, '[data-do=setup]');
    await button(page, '[data-setup-tab=online]');
    await page.locator('[name=name]').fill('Web Pine');
    await button(page, '#setup-form [type=submit]');
    const code = (await page.locator('.network-code').innerText()).trim();
    check(/^[A-Z2-9]{6}$/.test(code), 'Invalid created table');
    stage = 'Android guest admission and chat';
    const android = guard(
      await device.start(endpoint, code, active),
      'Android UI instrumentation',
      passedInstrumentation
    );
    android.catch(() => {});
    await button(page, '[data-table-open]');
    await page.locator('.talk-line').filter({ hasText: 'Greetings from Android' }).waitFor();
    active();
    stage = 'Swift guest admission and reply';
    const journal = path.join(privateRoot, 'swift-seat.json');
    const swift = guard(
      children.start(path.join(bin, 'Seat'), [origin, code, journal], {
        ...options,
        label: 'Swift seat',
        timeout: 260_000
      }),
      'Swift native journal/turn check',
      (out) => out.code === 0 && out.text.includes('Swift seat restored its fifth operation')
    );
    swift.catch(() => {});
    await page.locator('.talk-line').filter({ hasText: 'Greetings from Swift' }).waitFor();
    await page.locator('#table-message').fill('Greetings from browser');
    await button(page, '[data-talk=send]');
    await page.locator('.talk-line').filter({ hasText: 'Greetings from browser' }).waitFor();
    await page.screenshot({ path: path.join(report, 'lobby.png') });
    await button(page, '[data-talk=close]');
    await page.locator('.lobby-seat').nth(2).waitFor();
    stage = 'three confirmed player turns';
    await button(page, '[data-do=start-room]');
    await button(page, '[data-do=step]');
    const placement = page.locator('.tile-tools [data-do=confirm]');
    await placement.waitFor();
    for (let angle = 0; angle < 4 && !(await placement.isEnabled()); angle++)
      await button(page, '.tile-tools [data-do=rotate]');
    await button(page, '.tile-tools [data-do=confirm]');
    await button(page, '[data-action=pass]');
    await button(page, '[data-do=confirm]');
    await button(page, '#game-screen [data-table-open]');
    const marker = page.locator('.talk-line').filter({ hasText: 'Swift marker' });
    await marker.locator('[data-pin-x][data-pin-y]').click();
    check(
      (await page.locator('#board').isVisible()) &&
        !(await page.locator('#table-talk').isVisible()),
      'Browser did not focus the pinned tile'
    );
    await Promise.race([Promise.all([android, swift]), interrupted]);
    active();
    const room = JSON.parse(await fs.readFile(path.join(dataDir, code + '.json'), 'utf8'));
    const log = JSON.parse(
      await fs.readFile(path.join(dataDir, 'chat', room.tableId + '.json'), 'utf8')
    );
    const tiles = JSON.parse(await fs.readFile(path.join(dist, 'data/tiles.json'), 'utf8'));
    result = verifyMatch(
      room.record,
      tiles,
      log.entries.map((r) => r.event)
    );
    await page.screenshot({ path: path.join(report, 'board.png') });
  } catch (error) {
    // Errors produced by Playwright/HTTP may contain page details. Keep stored output bounded
    // to our own conditions rather than persisting request bodies, room grants or native device logs.
    failed =
      aborted ||
      (error instanceof CheckFailure
        ? error
        : new CheckFailure('Browser or local test runtime failed'));
  } finally {
    clearTimeout(overall);
    const cleanup = await Promise.allSettled([browser?.close(), device?.stop()]);
    try {
      await device?.release();
    } catch {
      failed ??= new CheckFailure('Owned adb reverse cleanup failed');
    }
    if (server?.listening) {
      const ended = once(server, 'close');
      server.close();
      server.closeAllConnections();
      await ended;
    }
    try {
      await device?.unlock();
    } catch {
      failed ??= new CheckFailure('Device coordination lock cleanup failed');
    }
    await children.close();
    if (cleanup.some((r) => r.status === 'rejected'))
      failed ??= new CheckFailure('A test-owned process could not be verified during cleanup');
    await fs.rm(privateRoot, { recursive: true, force: true });
    process.removeListener('SIGINT', interrupt);
    process.removeListener('SIGTERM', interrupt);
  }
  if (aborted) failed ??= aborted;
  await fs.writeFile(
    path.join(report, 'result.json'),
    JSON.stringify(failed ? { passed: false, stage } : { passed: true, ...result }, null, 2) + '\n'
  );
  if (failed) throw new CheckFailure(stage + ' — ' + failed.message);
  console.log(
    'PASS: web host, native Android turn, restored Swift occupant phase, three authors and one board pin.'
  );
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    await run(serialArgument(process.argv.slice(2)));
  } catch (error) {
    console.error(error instanceof CheckFailure ? error.message : 'Local mixed-table setup failed');
    process.exitCode = 1;
  }
}
