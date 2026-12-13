// Started only by voice-check.py inside the ephemeral LiveKit fixture.
import http from 'node:http';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { setTimeout as pause } from 'node:timers/promises';
import { createRoomServer } from '../../Portable/scripts/server.mjs';
import { configuredMedia } from '../../Portable/scripts/media.mjs';
import { WebhookReceiver, TrackSource } from '../../Portable/scripts/vendor/livekit-server.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const [mode, chrome, work, serial] = process.argv.slice(2);
const children = new Set(),
  pendingBrowserClose = new Set(),
  states = new Set(),
  peers = new Map(),
  seats = [];
const startupStep = /^(source|listener)-(browser-launch|browser-context|navigation|page-module|activation|audio-context|sdk-load|config|admission|grant|signaling|publication|ice|webhook)$/;
const startup = { source: 'source-browser-launch', listener: 'listener-browser-launch' };
let game,
  control,
  controlOrigin,
  code,
  failure,
  xcode,
  cliResult = null,
  diagnostic;
function fail(category) {
  failure ||= category;
}
function cleanEnv(keys) {
  return Object.fromEntries(keys.filter((k) => process.env[k]).map((k) => [k, process.env[k]]));
}
const clean = cleanEnv([
  'PATH',
  'HOME',
  'TMPDIR',
  'USER',
  'LOGNAME',
  'LANG',
  'LC_ALL',
  'DEVELOPER_DIR',
  'XDG_CACHE_HOME',
  'XDG_CONFIG_HOME'
]);
function begin(exe, args, env, onExit, stdio = 'ignore') {
  const task = spawn(exe, args, { env, stdio, cwd: root });
  children.add(task);
  task.on('error', () => fail('child-launch'));
  task.on('close', (code) => {
    children.delete(task);
    onExit(code);
  });
  return task;
}
async function openBrowser(role) {
  const name = role === 'source' ? 'source' : 'listener';
  // This child sees no SFU administration environment, seat capability or Xcode configuration.
  const env = cleanEnv(['PATH', 'USER', 'LOGNAME', 'LANG', 'LC_ALL', 'PLAYWRIGHT_BROWSERS_PATH']);
  const privateHome = await fs.mkdtemp(path.join(work, 'browser-' + role + '-'));
  Object.assign(env, { HOME: privateHome, USERPROFILE: privateHome, TMPDIR: privateHome,
    XDG_CONFIG_HOME: privateHome, XDG_CACHE_HOME: privateHome });
  const peer = begin(process.execPath, [path.join(root, '.scripts/apple/voice-browser.mjs'),
    controlOrigin + '/' + role, chrome], env, () => fail('browser-exit'), ['ignore', 'ignore', 'ignore', 'ipc']);
  pendingBrowserClose.add(peer);
  let activated = false;
  peer.on('message', (message) => {
    if (message === 'activated') activated = true;
    else if (message === 'closed') pendingBrowserClose.delete(peer);
    else if (message === 'failed') fail(startup[name]);
    else if (message === 'browser-lost') fail('browser-exit');
    else if (['browser-launch', 'browser-context', 'navigation', 'page-module', 'activation'].includes(message))
      startup[name] = name + '-' + message;
    else fail('peer');
  });
  await until(() => activated, 110, () => startup[name]);
}
function listen(server, port = 0) {
  return new Promise((ok, no) => {
    server.once('error', no);
    server.listen(port, '127.0.0.1', ok);
  });
}
async function until(check, seconds, category) {
  const limit = Date.now() + seconds * 1000;
  while (!check()) {
    if (failure || Date.now() > limit)
      throw Error(failure || (typeof category === 'function' ? category() : category));
    await pause(120);
  }
  if (failure) throw Error(failure);
}
function participant(id) {
  if (!peers.has(id)) peers.set(id, { joined: false, left: false, published: 0, microphone: 0 });
  return peers.get(id);
}
function status(stage, value) {
  if (typeof stage === 'string' && stage.startsWith('pending-') && startupStep.test(stage.slice(8))) {
    const step = stage.slice(8);
    startup[step.startsWith('source-') ? 'source' : 'listener'] = step;
    return;
  }
  if (stage === 'diagnostic' && mode !== 'simulator') {
    diagnostic = Object.fromEntries(
      ['peak', 'energy', 'step', 'inspected']
        .filter((k) => Number.isSafeInteger(value?.[k]) && value[k] >= 0 && value[k] < 1000000)
        .map((k) => [k, value[k]])
    );
    return;
  }
  if (startupStep.test(stage) ||
    /^(listener|source)-(table|grant|membership|subscribe|receipt|silent-control|decoded-signal|transport|sdk)$/.test(
      stage
    )
  ) {
    fail(stage);
    return;
  }
  if (stage === 'source' && !code && /^[A-Z0-9]{6}$/.test(value)) {
    code = value;
    states.add(stage);
    return;
  }
  if (['challenge', 'receipt', 'departure', 'decoded', 'rejected-silence'].includes(stage)) {
    states.add(stage);
    return;
  }
  fail('peer');
}
async function main() {
  if (!['simulator', 'positive', 'silent'].includes(mode)) throw Error('mode');
  const gamePort = Number(process.env.TUNDRA_TEST_GAME_PORT);
  const gameOrigin = 'http://127.0.0.1:' + gamePort;
  // The simulator test accepts only the named localhost endpoint. Browser HTTP, signaling,
  // admin and webhook traffic use the same literal IPv4 family as the fixture's bindings.
  const appleOrigin = 'http://localhost:' + gamePort;
  const signaling = new URL(process.env.LIVEKIT_URL);
  if (signaling.protocol !== 'ws:' || signaling.hostname !== '127.0.0.1') throw Error('loopback');
  const media = configuredMedia({ ...process.env, LIVEKIT_URL: signaling.origin });
  const verifier = new WebhookReceiver(process.env.LIVEKIT_API_KEY, process.env.LIVEKIT_API_SECRET);
  const grant = media.grant.bind(media),
    webhook = media.webhook.bind(media);
  media.grant = async (table, member) => {
    const result = await grant(table, member);
    if (!seats.includes(member.id)) seats.push(member.id);
    if (seats.length > 2) fail('unexpected-seat');
    return result;
  };
  media.webhook = async (body, authorization, allowed) => {
    await webhook(body, authorization, allowed);
    const e = await verifier.receive(body, authorization);
    const id = e.participant?.identity;
    if (!id) return;
    if (!seats.includes(id)) {
      fail('unexpected-media-seat');
      return;
    }
    const peer = participant(id);
    if (e.event === 'participant_joined') peer.joined = true;
    if (e.event === 'participant_left') peer.left = true;
    if (e.event === 'track_published') {
      peer.published++;
      if (e.track?.source === TrackSource.MICROPHONE) peer.microphone++;
      if (id === seats[1]) fail('listener-published');
    }
  };
  const dist = path.join(work, 'dist');
  await fs.mkdir(path.join(dist, 'data'), { recursive: true });
  await fs.copyFile(path.join(root, 'Specs/tile_db_new.json'), path.join(dist, 'data/tiles.json'));
  control = http.createServer(async (req, res) => {
    try {
      if (req.headers.host !== new URL(controlOrigin).host) {
        res.writeHead(403).end();
        return;
      }
      const url = new URL(req.url, controlOrigin);
      res.setHeader('Cache-Control', 'no-store');
      res.setHeader('Referrer-Policy', 'no-referrer');
      res.setHeader('Permissions-Policy', 'microphone=(), camera=(), geolocation=()');
      if (req.method === 'POST' && url.pathname === '/status' && req.headers.origin === controlOrigin) {
        let body = '';
        for await (const chunk of req) {
          body += chunk;
          if (body.length > 256) throw Error();
        }
        const event = JSON.parse(body);
        status(event.stage, event.code);
        res.writeHead(204).end();
        return;
      }
      if (req.method !== 'GET') {
        res.writeHead(405).end();
        return;
      }
      if (['/source', '/receiver'].includes(url.pathname)) {
        res.writeHead(200, {
          'Content-Type': 'text/html',
          'Content-Security-Policy':
            "default-src 'none'; script-src 'self'; connect-src 'self' " +
            gameOrigin +
            ' ' +
            signaling.origin +
            ' ' + signaling.origin.replace(/^ws:/, 'http:') + '; media-src blob:'
        });
        res.end(
          '<!doctype html><meta charset=utf-8><title>Private audio diagnostic</title><button id=start>Start synthetic audio</button><script type=module src=/peer.js></script>'
        );
      } else if (url.pathname === '/config') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ game: gameOrigin, signaling: signaling.origin, code, silent: mode === 'silent' }));
      } else if (url.pathname === '/peer.js' || url.pathname === '/sdk.js') {
        const filename =
          url.pathname === '/peer.js'
            ? '.scripts/apple/voice-peer.mjs'
            : 'Portable/vendor/livekit-browser.js';
        res.writeHead(200, { 'Content-Type': 'text/javascript' });
        res.end(await fs.readFile(path.join(root, filename)));
      } else res.writeHead(404).end();
    } catch {
      res.writeHead(400).end();
    }
  });
  await listen(control);
  controlOrigin = 'http://127.0.0.1:' + control.address().port;
  game = createRoomServer({
    dist,
    dataDir: path.join(work, 'tables'),
    allowedOrigins: [controlOrigin],
    pollMs: 500,
    media
  });
  await listen(game, gamePort);
  await openBrowser('source');
  await until(() => code && seats.length === 1 && participant(seats[0]).microphone === 1, 45, () => startup.source);
  if (mode === 'simulator') {
    const scratch = path.join(root, '.temp/apple');
    xcode = begin(
      'xcodebuild',
      [
        '-project',
        path.join(root, 'TundraClans.xcodeproj'),
        '-scheme',
        'apple-voice-qualification',
        '-configuration',
        'Debug',
        '-destination',
        'id=' + serial,
        '-derivedDataPath',
        path.join(scratch, 'DerivedData'),
        '-clonedSourcePackagesDirPath',
        path.join(scratch, 'SourcePackages'),
        '-disableAutomaticPackageResolution',
        '-parallel-testing-enabled',
        'NO',
        '-collect-test-diagnostics',
        'never',
        '-maximum-test-execution-time-allowance',
        '150',
        '-test-timeouts-enabled',
        'YES',
        '-only-testing:app-ios-voice-tests/AppleReceiveOnlyVoiceTests/testDecodesBrowserTonesAfterSilentControl',
        '-resultBundlePath',
        path.join(work, 'private.xcresult'),
        'TUNDRA_APPLE_VOICE_ENDPOINT=' + appleOrigin,
        'TUNDRA_APPLE_VOICE_CODE=' + code,
        'test'
      ],
      clean,
      (code) => {
        cliResult = code;
        if (code !== 0) fail('native-test');
      }
    );
  } else await openBrowser('receiver');
  await until(
    () => seats.length === 2 && participant(seats[1]).joined,
    mode === 'simulator' ? 260 : 40,
    mode === 'simulator' ? 'listener-join' : () => startup.listener
  );
  await until(() => states.has('challenge'), 40, 'silent-window');
  await until(() => states.has(mode === 'silent' ? 'rejected-silence' : 'receipt'), 65, 'decoded-window');
  await until(() => states.has('departure') && participant(seats[1]).left, 35, 'listener-leave');
  if (xcode) await until(() => cliResult !== null, 40, 'native-exit');
  if (
    participant(seats[1]).published !== 0 ||
    participant(seats[0]).published !== 1 ||
    !participant(seats[0]).joined ||
    (mode === 'positive' && !states.has('decoded')) ||
    (mode === 'silent' && (states.has('receipt') || states.has('decoded')))
  )
    throw Error('media-evidence');
  return {
    mode,
    verdict: 'pass',
    sourceTracks: participant(seats[0]).published,
    listenerTracks: participant(seats[1]).published,
    silence: states.has('challenge'),
    sequence: states.has('receipt'),
    departure: states.has('departure') && participant(seats[1]).left
  };
}
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => fail('cancelled'));
let outcome;
try {
  outcome = await main();
} catch (error) {
  const safe = [
    'mode',
    'loopback',
    'child-launch',
    'browser-exit',
    'peer',
    'unexpected-seat',
    'unexpected-media-seat',
    'listener-published',
    'source-start',
    'native-test',
    'listener-join',
    'silent-window',
    'decoded-window',
    'listener-leave',
    'native-exit',
    'media-evidence',
    'cancelled'
  ];
  const category = error?.message;
  const known =
    safe.includes(category) || startupStep.test(category) ||
    /^(listener|source)-(table|grant|membership|subscribe|receipt|silent-control|decoded-signal|transport|sdk)$/.test(
      category
    );
  outcome = {
    mode,
    verdict: 'fail',
    at: known ? category : 'setup',
    joined: seats.length === 2 && participant(seats[1]).joined,
    challenge: states.has('challenge'),
    receipt: states.has('receipt'),
    diagnostic
  };
} finally {
  for (const child of children) {
    if (child.connected) child.send('close', () => {});
    else child.kill('SIGTERM');
  }
  const until = Date.now() + 8000;
  while (children.size && Date.now() < until) await pause(80);
  if ((children.size || pendingBrowserClose.size) && outcome?.verdict === 'pass')
    outcome = { mode, verdict: 'fail', at: 'browser-cleanup' };
  for (const child of children) child.kill('SIGKILL');
  for (const server of [game, control]) {
    server?.closeAllConnections();
    server?.close();
  }
}
process.stdout.write('VOICE-QA ' + JSON.stringify(outcome) + '\n');
if (outcome.verdict !== 'pass') process.exitCode = 1;
