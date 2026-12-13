import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { once } from 'node:events';
import { createHmac, randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createRoomServer } from './server.mjs';
import { ChatLog, CHAT_LIMIT } from './room-chat.mjs';
import { configuredMedia } from './media.mjs';

const portable = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
async function setup(t, media = null, gameSeed) {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'tc-table-'));
  const dist = path.join(root, 'web'),
    dataDir = path.join(root, 'data');
  await fs.mkdir(path.join(dist, 'data'), { recursive: true });
  await fs.copyFile(
    path.join(portable, '../Specs/tile_db_new.json'),
    path.join(dist, 'data/tiles.json')
  );
  let app, base;
  async function start() {
    app = createRoomServer({ dist, dataDir, media, pollMs: 250, gameSeed });
    app.listen(0, '127.0.0.1');
    await once(app, 'listening');
    base = 'http://127.0.0.1:' + app.address().port + '/api/v1/';
  }
  async function stop() {
    const done = once(app, 'close');
    app.close();
    app.closeAllConnections();
    await done;
  }
  await start();
  t.after(async () => {
    await stop();
    await fs.rm(root, { recursive: true });
  });
  async function api(route, token, body) {
    const headers = { Accept: 'application/json' };
    if (token) headers.Authorization = 'Bearer ' + token;
    if (body) headers['Content-Type'] = 'application/json';
    const res = await fetch(base + route, {
      method: body ? 'POST' : 'GET',
      headers,
      body: body && JSON.stringify(body)
    });
    return { status: res.status, ...(await res.json()) };
  }
  const host = randomBytes(32).toString('base64url'),
    guest = randomBytes(32).toString('base64url');
  const h = await api('rooms', host, { mode: 'hg-classic', name: 'A' });
  const route = 'rooms/' + h.view.code;
  const g = await api(route + '/join', guest, { name: 'B' });
  return {
    api,
    route,
    code: h.view.code,
    host,
    guest,
    hostID: h.view.memberId,
    guestID: g.view.memberId,
    table: h.view.tableId,
    dataDir,
    async restart() {
      await stop();
      await start();
    }
  };
}
function op(id, base, type, data) {
  return { version: 1, id: 'event-id-' + id, base, type, ...data };
}

// Real HTTP peers share one ordered log independently of game revisions. Lost acknowledgements
// replay the accepted operation after restart, while collisions and seat impersonation cannot append.
test('chat has independent durable order, safe retry, replies, plain text, pins and projection', async (t) => {
  const f = await setup(t);
  const { api, route, host, guest } = f;
  assert.equal((await api(route + '/chat', null)).status, 401);
  assert.equal((await api(route + '/chat', randomBytes(32).toString('base64url'))).status, 401);
  const a = op(1, 0, 'text', { text: '  Northern <fire>  ' });
  const first = await api(route + '/chat', host, a);
  assert.equal(first.event.text, 'Northern <fire>');
  assert.equal(first.event.memberId, f.hostID);
  assert.equal(first.event.seq, 1);
  assert.deepEqual((await api(route + '/chat', host, a)).event, first.event);
  assert.equal((await api(route + '/chat', host, { ...a, text: 'replacement' })).status, 409);
  assert.equal((await api(route + '/chat', guest, op(2, 1, 'pin', { x: 0, y: 0 }))).status, 422);
  const second = await api(
    route + '/chat',
    guest,
    op(2, 1, 'reaction', { reaction: 'nice', replyTo: 1 })
  );
  assert.equal(second.event.replyTo, 1);
  assert.equal(second.event.name, 'B');
  assert.equal(
    (await api(route + '/chat', guest, op(3, 2, 'text', { text: 'bad\u202etext' }))).status,
    400
  );
  assert.equal(
    (await api(route + '/chat', guest, op(4, 2, 'text', { text: 'a'.repeat(281) }))).status,
    400
  );
  assert.equal(
    (await api(route + '/chat', guest, op(3, 2, 'text', { text: 'hello', replyTo: 81 }))).status,
    422
  );
  assert.equal((await api(route + '?after=-1', host)).view.revision, 2);
  const started = await api(route + '/start?projection=1', host, { revision: 2 });
  assert.equal(started.view.projection.board.length, 1);
  assert.ok(started.view.projection.legalPlacements.length > 0);
  assert.deepEqual((await api(route + '?projection=1', guest)).view.projection.legalPlacements, []);
  assert.ok(!Object.hasOwn(started.view.projection, 'decks'));
  assert.equal((await api(route + '/chat', host, op(4, 2, 'pin', { x: 9, y: 9 }))).status, 422);
  assert.equal(
    (await api(route + '/chat', host, op(4, 2, 'pin', { x: 0, y: 0, text: 'Here' }))).event.seq,
    3
  );
  assert.equal((await api(route + '/chat?after=2', guest)).chat.events.length, 1);
  await f.restart();
  assert.equal((await api(route, host)).view.tableId, f.table);
  const chat = (await api(route + '/chat?after=-1', guest)).chat;
  assert.deepEqual(
    chat.events.map((e) => e.seq),
    [1, 2, 3]
  );
  assert.equal(chat.reset, true);
  assert.deepEqual((await api(route + '/chat', host, a)).event, first.event);
  const unknown = await api(route + '/voice', host, { version: 1 });
  assert.equal(unknown.status, 503);
});

// A leaving seat must not receive messages through a pending poll. Retiring the last seat removes
// its archive. A new incarnation of the old six-character room code gets a different private log.
test('seat departure rechecks pending chat authorization and retires the archive', async (t) => {
  const f = await setup(t);
  await f.api(f.route + '/chat', f.host, op('0', 0, 'text', { text: 'before' }));
  const pending = f.api(f.route + '/chat?after=1', f.guest);
  await new Promise((resolve) => setTimeout(resolve, 30));
  await f.api(f.route + '/leave', f.guest, {});
  assert.equal((await pending).status, 401);
  assert.equal(
    (await f.api(f.route + '/chat', f.guest, op(2, 1, 'text', { text: 'late' }))).status,
    401
  );
  await f.api(f.route + '/leave', f.host, {});
  assert.deepEqual(await fs.readdir(path.join(f.dataDir, 'chat')), []);
});

// Rate bounds survive process restart. The fixed-size log signals a pruned cursor, rejects an
// evicted operation at its original base and accepts a fresh operation at the current head.
test('retention, restart-resistant rate limiting and evicted retries', async (t) => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'tc-log-'));
  t.after(() => fs.rm(root, { recursive: true }));
  let now = Date.now();
  const member = { id: 'm-' + 'a'.repeat(32), name: 'A' },
    table = 'e'.repeat(32);
  let log = new ChatLog(root, () => now);
  const first = op(1, 0, 'text', { text: 'one' });
  log.append(table, member, first);
  for (let n = 2; n <= 8; n++)
    log.append(table, member, op(n, n - 1, 'reaction', { reaction: 'hello' }));
  log = new ChatLog(root, () => now);
  assert.throws(
    () => log.append(table, member, op(9, 8, 'text', { text: 'fast' })),
    (e) => e.status === 429
  );
  assert.equal(log.append(table, member, first).event.seq, 1);
  for (let n = 9; n <= CHAT_LIMIT + 4; n++) {
    now += 10_001;
    log.append(table, member, op(n, n - 1, 'text', { text: 'snow' }));
  }
  const page = log.history(table, 0);
  assert.equal(page.events.length, CHAT_LIMIT);
  assert.equal(page.first, 5);
  assert.equal(page.reset, true);
  assert.throws(
    () => log.append(table, member, first),
    (e) => e.status === 409
  );
  assert.equal(log.history(table, page.head + 1).reset, true);
  assert.equal(
    log.append(table, member, op('fresh', page.head, 'text', { text: 'fresh' })).event.seq,
    page.head + 1
  );
});

// Verify JWT claims and HMAC with an independent implementation. Only a verified table seat
// can obtain this short-lived grant; no seat token, room administration, camera or data grant leaks.
test('voice grants are scoped, short-lived, authenticated and independent of seat secrets', async (t) => {
  const key = randomBytes(18).toString('hex'),
    secret = randomBytes(32).toString('hex');
  const media = configuredMedia({
    LIVEKIT_URL: 'ws://127.0.0.1:7880',
    LIVEKIT_API_KEY: key,
    LIVEKIT_API_SECRET: secret
  });
  const f = await setup(t, media),
    out = await f.api(f.route + '/voice', f.host, { version: 1 });
  assert.equal(out.status, 200);
  assert.equal(out.voice.identity, f.hostID);
  assert.equal(out.voice.room, 'tc-' + f.table);
  const [header, payload, signature] = out.voice.token.split('.');
  assert.ok(
    createHmac('sha256', secret)
      .update(header + '.' + payload)
      .digest('base64url') === signature
  );
  const claims = JSON.parse(Buffer.from(payload, 'base64url'));
  assert.equal(claims.sub, f.hostID);
  assert.ok(claims.exp * 1000 <= Date.now() + 91_000);
  assert.equal(claims.video.roomJoin, true);
  assert.equal(claims.video.room, out.voice.room);
  assert.deepEqual(claims.video.canPublishSources, ['microphone']);
  assert.equal(claims.video.canPublishData, false);
  assert.ok(!claims.video.roomAdmin && !claims.video.roomCreate && !claims.video.roomRecord);
  assert.ok(!JSON.stringify(claims).includes(f.host));
  assert.equal((await f.api(f.route + '/voice', out.voice.token, { version: 1 })).status, 401);
  assert.equal((await f.api(f.route + '/voice', null, { version: 1 })).status, 401);
  for (let i = 1; i < 10; i++)
    assert.equal((await f.api(f.route + '/voice', f.host, { version: 1 })).status, 200);
  assert.equal((await f.api(f.route + '/voice', f.host, { version: 1 })).status, 429);
});

// Importing a pre-communication v1 room retains existing credentials and game revision. Its
// table and member IDs survive restart and host transfer. A corrupt chat never overwrites the game.
test('migration and corrupt chat isolation preserve the game', async (t) => {
  const f = await setup(t);
  const file = path.join(f.dataDir, f.code + '.json');
  const legacy = JSON.parse(await fs.readFile(file));
  delete legacy.tableId;
  for (const p of legacy.players) delete p.id;
  await fs.writeFile(file, JSON.stringify(legacy));
  await f.restart();
  const before = (await f.api(f.route, f.guest)).view;
  assert.equal(before.revision, 2);
  await f.api(f.route + '/leave', f.host, {});
  await f.restart();
  const after = (await f.api(f.route, f.guest)).view;
  assert.equal(after.tableId, before.tableId);
  assert.equal(after.memberId, before.memberId);
  assert.equal(after.host, true);
  await fs.mkdir(path.join(f.dataDir, 'chat'), { recursive: true });
  const bad = path.join(f.dataDir, 'chat', after.tableId + '.json');
  await fs.writeFile(bad, 'bad');
  assert.equal((await f.api(f.route + '/chat', f.guest)).status, 503);
  assert.equal((await f.api(f.route, f.guest)).status, 200);
  assert.equal(await fs.readFile(bad, 'utf8'), 'bad');
});

class Store {
  entries = new Map();
  writable = true;
  get length() {
    return this.entries.size;
  }
  key(i) {
    return [...this.entries.keys()][i];
  }
  getItem(key) {
    return this.entries.get(key) || null;
  }
  setItem(key, value) {
    if (!this.writable) throw Error('Storage disabled');
    this.entries.set(key, value);
  }
  removeItem(key) {
    this.entries.delete(key);
  }
}
async function until(predicate) {
  const until = Date.now() + 3000;
  while (!predicate() && Date.now() < until) await new Promise((r) => setTimeout(r, 10));
  assert.ok(predicate());
}

// Simulate only loss of the acknowledgement after a real HTTP append. Reloading the channel
// reconciles that same operation with durable history, and another seat cannot load its cache.
test('client recovers a lost chat acknowledgement, offline snapshot and quota failure', async (t) => {
  const { TableChannel } = await import('../net/table-channel.js');
  const f = await setup(t),
    storage = new Store(),
    view = { memberId: f.hostID, tableId: f.table, connected: true };
  const client = {
    view,
    epoch: 'epoch-1',
    tableRequest: async (route, expected, opt) => {
      const data = await f.api(f.route + '/' + route, f.host, opt.body);
      if (data.status !== 200)
        throw Object.assign(Error('Room request failed'), { status: data.status });
      if (opt.body && lose) {
        channel.stop();
        throw Error('Simulated lost acknowledgement');
      }
      return data;
    }
  };
  let lose = true;
  const channel = new TableChannel(() => {}, storage);
  channel.update(client, view);
  await until(() => channel.state === 'ready');
  await assert.rejects(
    channel.send({ type: 'text', text: 'Arrived once.' }),
    /lost acknowledgement/
  );
  assert.ok(channel.pending);
  const retry = channel.pending;
  lose = false;
  const resumed = new TableChannel(() => {}, storage);
  t.after(() => {
    channel.stop();
    resumed.stop();
  });
  resumed.update(client, { ...view, connected: false });
  assert.equal(resumed.state, 'offline');
  assert.equal(resumed.pending.id, retry.id);
  resumed.update(client, view);
  await until(() => resumed.head === 1 && resumed.state === 'ready');
  assert.equal(resumed.pending, null);
  assert.equal(resumed.events.length, 1);
  assert.equal((await f.api(f.route + '/chat', f.host, retry)).head, 1);
  storage.writable = false;
  await resumed.send({ type: 'reaction', reaction: 'thanks' });
  await until(() => resumed.head === 2);
  assert.equal(resumed.cache, 'memory');
  storage.writable = true;
  await until(() => resumed.cache === 'stored');
  resumed.update(client, { ...view, connected: false });
  await assert.rejects(resumed.send({ type: 'text', text: 'offline' }), /offline/);
  const outsider = new TableChannel(() => {}, storage);
  outsider.update(
    { ...client, view: { ...view, memberId: f.guestID } },
    { ...view, memberId: f.guestID, connected: false }
  );
  assert.deepEqual(outsider.events, []);
  outsider.stop();
  assert.equal((await f.api(f.route + '/chat?after=-1', f.guest)).chat.events.length, 2);
});

// Invalid media configuration and a forged webhook must fail closed without disabling text chat
// on a server explicitly running without media; grants are rejected for unknown protocol versions.
test('media config and webhook reject missing credentials, cleartext public endpoints and unauthenticated events', async (t) => {
  assert.equal(configuredMedia({}), null);
  assert.throws(() => configuredMedia({ LIVEKIT_URL: 'wss://voice.example.org' }), /Configure/);
  const key = randomBytes(16).toString('hex'),
    secret = randomBytes(32).toString('hex');
  assert.throws(
    () =>
      configuredMedia({
        LIVEKIT_URL: 'ws://voice.example.org',
        LIVEKIT_API_KEY: key,
        LIVEKIT_API_SECRET: secret
      }),
    /Invalid LiveKit/
  );
  const f = await setup(
    t,
    configuredMedia({
      LIVEKIT_URL: 'ws://127.0.0.1:7880',
      LIVEKIT_API_KEY: key,
      LIVEKIT_API_SECRET: secret
    })
  );
  assert.equal((await f.api('media/webhook', f.host, { event: 'participant_joined' })).status, 401);
  assert.equal((await f.api(f.route + '/voice', f.host, { version: 8 })).status, 400);
  assert.equal(
    (await f.api(f.route + '/chat', f.host, op('safe', 0, 'text', { text: 'Still here' }))).status,
    200
  );
});

// Two tabs can share a seat's confirmed history while retaining independent unsent operations.
// Each tab recovers and commits only its original message, even after both lose connectivity.
test('same-seat tabs retain separate pending messages across reloads', async (t) => {
  const { TableChannel } = await import('../net/table-channel.js');
  const f = await setup(t),
    disk = new Store(),
    firstTab = new Store(),
    secondTab = new Store();
  const view = { tableId: f.table, memberId: f.hostID, connected: true };
  let online = false;
  const client = {
    view,
    epoch: 'test-epoch',
    tableRequest: async (route, expected, opt) => {
      if (opt.body && !online) throw Error('Network unavailable');
      const data = await f.api(f.route + '/' + route, f.host, opt.body);
      if (data.status !== 200) throw Object.assign(Error('Chat error'), { status: data.status });
      return data;
    }
  };
  const channels = [];
  function make(tab) {
    const c = new TableChannel(() => {}, disk, tab);
    channels.push(c);
    c.update(client, view);
    return c;
  }
  t.after(() => channels.forEach((c) => c.stop()));
  const a = make(firstTab),
    b = make(secondTab);
  await until(() => a.state === 'ready' && b.state === 'ready');
  await assert.rejects(a.send({ type: 'text', text: 'From the first tab' }), /Network unavailable/);
  await assert.rejects(
    b.send({ type: 'text', text: 'From the second tab' }),
    /Network unavailable/
  );
  const aID = a.pending.id,
    bID = b.pending.id;
  assert.notEqual(aID, bID);
  a.stop();
  b.stop();
  online = true;
  const restoredA = make(firstTab),
    restoredB = make(secondTab);
  await until(() => restoredA.state === 'ready' && restoredB.state === 'ready');
  assert.equal(restoredA.pending.id, aID);
  assert.equal(restoredB.pending.id, bID);
  await restoredA.send();
  await restoredB.send();
  await until(() => restoredA.head === 2 && restoredB.head === 2);
  assert.deepEqual(
    restoredA.events.map((e) => e.id),
    [aID, bID]
  );
  assert.equal(restoredA.pending, null);
  assert.equal(restoredB.pending, null);
});

// A blocked auxiliary archive delete cannot resurrect the last seat. The private retirement
// marker is retried at restart and removed only once the archive is actually gone.
test('last seat closes durably while chat cleanup is temporarily blocked', async (t) => {
  let cutoffs = 0;
  const f = await setup(t, {
    close: async () => {
      cutoffs++;
    },
    remove: async () => {}
  });
  await f.api(f.route + '/chat', f.host, op('retain', 0, 'text', { text: 'Before closure' }));
  await f.api(f.route + '/leave', f.guest, {});
  const archive = path.join(f.dataDir, 'chat', f.table + '.json');
  const held = archive + '.backup';
  await fs.rename(archive, held);
  await fs.mkdir(archive);
  await fs.writeFile(path.join(archive, 'fixture'), 'occupied');
  const left = await f.api(f.route + '/leave', f.host, {});
  assert.equal(left.status, 200);
  assert.equal(left.left, true);
  assert.equal((await f.api(f.route, f.host)).status, 404);
  assert.equal((await f.api(f.route + '/leave', f.host, {})).left, true);
  assert.equal(cutoffs, 1);
  assert.ok((await fs.readdir(f.dataDir)).includes('.retired-' + f.table + '.json'));
  await fs.rm(path.join(archive, 'fixture'));
  await fs.rmdir(archive);
  await fs.rename(held, archive);
  await f.restart();
  assert.equal((await f.api(f.route, f.host)).status, 404);
  assert.deepEqual(await fs.readdir(path.dirname(archive)), []);
  assert.ok(!(await fs.readdir(f.dataDir)).some((name) => name.startsWith('.retired-')));
});

// A POST can be acknowledged at sequence 2 before the client's poll reveals sequence 1.
// Display and cache the receipt immediately; resume from cursor 0 until the gap is filled.
test('out-of-order confirmed chat is visible offline without skipping unseen messages', async (t) => {
  const { TableChannel } = await import('../net/table-channel.js');
  const f = await setup(t),
    disk = new Store(),
    tab = new Store();
  const view = { tableId: f.table, memberId: f.hostID, connected: true };
  let release,
    hold = false;
  const gate = new Promise((r) => {
    release = r;
  });
  let waiting = false;
  const routes = [];
  const client = {
    view,
    epoch: 'stable',
    tableRequest: async (route, expected, opt) => {
      if (!opt.body) {
        routes.push(route);
        if (hold) {
          waiting = true;
          await gate;
        }
      }
      const data = await f.api(f.route + '/' + route, f.host, opt.body);
      if (data.status !== 200) throw Error('Request failed');
      return data;
    }
  };
  const channel = new TableChannel(() => {}, disk, tab);
  t.after(() => {
    release();
    channel.stop();
  });
  channel.update(client, view);
  await until(() => channel.state === 'ready');
  hold = true;
  await until(() => waiting);
  await f.api(f.route + '/chat', f.guest, op('other', 0, 'text', { text: 'Intervening line' }));
  await channel.send({ type: 'text', text: 'Acknowledged here' });
  assert.equal(channel.head, 0);
  assert.deepEqual(
    channel.events.map((e) => e.seq),
    [2]
  );
  const restored = new TableChannel(() => {}, disk, tab);
  t.after(() => restored.stop());
  restored.update(client, { ...view, connected: false });
  assert.equal(restored.head, 0);
  assert.equal(restored.events[0].text, 'Acknowledged here');
  release();
  await until(() => channel.head === 2);
  assert.deepEqual(
    channel.events.map((e) => e.text),
    ['Intervening line', 'Acknowledged here']
  );
  assert.ok(routes.includes('chat?after=0'));
});

// The server's private seed source controls the deck; an HTTP client's proposed seed never does.
test('a configured local host deals its own reproducible deck', async t => {
  const { api, route, host } = await setup(t, null, () => 6);
  const started = await api(route + '/start?projection=1', host, { revision: 2, seed: 0 });
  assert.equal(started.view.record.seed, 6);
  const placements = started.view.projection.legalPlacements;
  assert.deepEqual(placements.filter(p => p.x === 1 && p.y === 0).map(p => p.rotation), [1]);
  assert.deepEqual(placements.filter(p => p.x === 0 && p.y === 1).map(p => p.rotation), [3]);
});
