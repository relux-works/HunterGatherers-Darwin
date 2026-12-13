// Runs in a private Node child. Only fixed stage names cross the parent IPC boundary.
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

const portable = createRequire(new URL('../../Portable/package.json', import.meta.url));

export function launchOptions(linuxLauncher, platform = process.platform) {
  if (linuxLauncher && platform !== 'linux') throw Error('browser-launch');
  return {
    headless: true, chromiumSandbox: true, timeout: 55_000,
    ...(linuxLauncher ? { executablePath: linuxLauncher } : {}),
    args: ['--allow-loopback-in-peer-connection', '--mute-audio',
      '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1']
  };
}

export function verifyPeerPage(url) {
  const page = new URL(url);
  if (page.protocol !== 'http:' || page.hostname !== '127.0.0.1' || !page.port ||
      page.username || page.password || page.search || page.hash ||
      !['/source', '/receiver'].includes(page.pathname)) throw Error('navigation');
}

export async function activateSyntheticPage(browser, url, stage) {
  verifyPeerPage(url);
  stage('browser-context');
  const context = await browser.newContext({ permissions: [], acceptDownloads: false, serviceWorkers: 'block' });
  await context.route('**/*', (route) => {
    const target = new URL(route.request().url());
    return target.protocol === 'http:' && target.hostname === '127.0.0.1'
      ? route.continue() : route.abort('blockedbyclient');
  });
  const page = await context.newPage();
  stage('navigation');
  const response = await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15_000 });
  if (!response?.ok() || page.url() !== url) throw Error('navigation');
  stage('page-module');
  const start = page.locator('#start[data-ready]');
  await start.waitFor({ state: 'visible', timeout: 15_000 });
  if (page.url() !== url) throw Error('navigation');
  stage('activation');
  await start.click({ timeout: 15_000 });
}

async function run(url, linuxLauncher) {
  if (!process.connected) throw Error('private-parent');
  verifyPeerPage(url);
  let browser, stopping = false, finish;
  const stopped = new Promise((resolve) => { finish = resolve; });
  const stop = () => { stopping = true; finish(); };
  for (const event of ['SIGINT', 'SIGTERM', 'disconnect']) process.once(event, stop);
  process.on('message', (message) => { if (message === 'close') stop(); });
  const report = (name) => { if (process.connected) process.send(name, () => {}); };
  try {
    report('browser-launch');
    // No browser channel or executable override on macOS: Playwright selects its locked shell.
    // The Linux option is solely for an explicitly supplied local qualification launcher.
    const { chromium } = portable('playwright');
    browser = await chromium.launch(launchOptions(linuxLauncher));
    if (stopping) return;
    browser.once('disconnected', () => { if (!stopping) report('browser-lost'); stop(); });
    await activateSyntheticPage(browser, url, report);
    if (!stopping) report('activated');
    await stopped;
  } catch {
    if (!stopping) { report('failed'); process.exitCode = 1; }
  } finally {
    stopping = true;
    if (browser) {
      try { await browser.close(); report('closed'); }
      catch { process.exitCode = 1; }
    }
    if (process.connected) process.disconnect();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)
  run(process.argv[2], process.argv[3]).catch(() => { process.exitCode = 1; });
