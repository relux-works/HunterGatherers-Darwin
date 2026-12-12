import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { once } from 'node:events';
import { randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createRoomServer } from './server.mjs';
import { legalActions, legalPlacements, restoreGame } from '../engine/index.js';
import { RoomClient } from '../net/client.js';

const portable = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const catalog = JSON.parse(
  await fs.readFile(path.join(portable, '../Specs/tile_db_new.json'), 'utf8')
);

async function fixture(t) {
  const box = await fs.mkdtemp(path.join(os.tmpdir(), 'tundra-room-'));
  const dist = path.join(box, 'public'),
    dataDir = path.join(box, 'private');
  await fs.mkdir(path.join(dist, 'data'), { recursive: true });
  await fs.writeFile(path.join(dist, 'data/tiles.json'), JSON.stringify(catalog));
  let server, endpoint;
  async function listen() {
    server = createRoomServer({ dist, dataDir, pollMs: 70 });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    endpoint = 'http://127.0.0.1:' + server.address().port + '/';
  }
  async function stop() {
    const done = once(server, 'close');
    server.close();
    server.closeAllConnections();
    await done;
  }
  await listen();
  t.after(async () => {
    await stop();
    await fs.rm(box, { recursive: true });
  });
  return {
    get endpoint() {
      return endpoint;
    },
    dataDir,
    async restart() {
      await stop();
      await listen();
    },
    async call(route, body, token, origin) {
      const headers = {};
      if (!token && body && (route === 'rooms' || route.endsWith('/join')))
        token = randomBytes(32).toString('base64url');
      if (body) headers['Content-Type'] = 'application/json';
      if (token) headers.Authorization = 'Bearer ' + token;
      if (origin) headers.Origin = origin;
      const res = await fetch(endpoint + 'api/v1/' + route, {
        method: body ? 'POST' : 'GET',
        headers,
        body: body && JSON.stringify(body)
      });
      return { status: res.status, ...(await res.json()) };
    }
  };
}

// A second seat joins. Only the current seat can change a running board, even with racing requests.
test('two devices play exactly one accepted move and restore the same committed record after server restart', async (t) => {
  const f = await fixture(t);
  const a = await f.call('rooms', { mode: 'tundra-clans', name: 'North' });
  assert.equal(a.status, 201);
  const base = 'rooms/' + a.view.code;
  const b = await f.call(base + '/join', { name: 'South' });
  assert.equal(b.view.seat, 1);
  assert.equal((await f.call(base + '/start', { revision: 2 }, b.token)).status, 409);
  const started = await f.call(base + '/start', { revision: 2 }, a.token);
  assert.equal(started.view.phase, 'playing');
  const current = restoreGame(started.view.record, catalog);
  const p = legalPlacements(current)[0];
  const move = { type: 'place', x: p.x, y: p.y, rotation: p.rotation };
  const command = { revision: started.view.revision, move };
  assert.equal((await f.call(base + '/move', command, b.token)).status, 409);
  const bad = await f.call(base + '/move', { ...command, move: { ...move, x: 9999 } }, a.token);
  assert.equal(bad.status, 422);
  assert.deepEqual((await f.call(base, null, a.token)).view.record, started.view.record);
  const results = await Promise.all([
    f.call(base + '/move', command, a.token),
    f.call(base + '/move', command, a.token)
  ]);
  assert.deepEqual(results.map((r) => r.status).sort(), [200, 409]);
  const accepted = results.find((r) => r.status === 200).view;
  assert.equal(accepted.record.moves.length, 1);
  assert.equal((await f.call(base)).status, 401);
  assert.equal((await f.call(base, null, 'x'.repeat(43))).status, 401);
  assert.equal((await f.call(base + '/join', { name: 'Late' })).status, 409);
  const persisted = await fs.readFile(path.join(f.dataDir, a.view.code + '.json'), 'utf8');
  assert.equal(persisted.includes(a.token) || persisted.includes(b.token), false);
  await f.restart();
  const resumed = await f.call(base, null, b.token);
  assert.deepEqual(resumed.view.record, accepted.record);
  assert.equal(resumed.view.seat, 1);
  const next = restoreGame(resumed.view.record, catalog);
  assert.ok(next.phase !== 'action' || legalActions(next).length > 0);
});

// A host can leave the lobby. Its token cannot occupy the transferred host seat.
test('lobby transfer, approved origin checks, seat cleanup and invalid rulesets', async (t) => {
  const f = await fixture(t);
  assert.equal((await f.call('rooms', { mode: 'no-such-pack', name: 'X' })).status, 400);
  assert.equal(
    (await f.call('rooms', { mode: 'hg-classic', name: 'X' }, null, 'https://invalid.example'))
      .status,
    403
  );
  const a = await f.call(
    'rooms',
    { mode: 'hg-classic', name: 'A' },
    null,
    'https://appassets.androidplatform.net'
  );
  const base = 'rooms/' + a.view.code;
  assert.equal((await f.call(base + '/start', { revision: 1 }, a.token)).status, 409);
  const b = await f.call(base + '/join', { name: 'B' });
  assert.equal((await f.call(base + '/leave', {}, a.token)).status, 200);
  assert.equal((await f.call(base, null, a.token)).status, 401);
  const remaining = await f.call(base, null, b.token);
  assert.equal(remaining.view.host, true);
  assert.equal(remaining.view.players.length, 1);
  await f.call(base + '/leave', {}, b.token);
  assert.equal((await f.call(base, null, b.token)).status, 404);
});

class Storage {
  values = new Map();
  getItem(key) {
    return this.values.get(key);
  }
  setItem(key, value) {
    this.values.set(key, value);
  }
  removeItem(key) {
    this.values.delete(key);
  }
}

async function until(predicate) {
  const end = Date.now() + 4000;
  while (!predicate() && Date.now() < end) await new Promise((resolve) => setTimeout(resolve, 10));
  assert.ok(predicate());
}

// Real network client instances observe remote moves and restore a read-only cached board before reconnecting.
test('client reconnects using its saved seat and refuses an offline move', async (t) => {
  const f = await fixture(t),
    storage = new Storage();
  const a = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage });
  const b = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  await a.host({ mode: 'hg-classic', name: 'A' });
  await b.join({ code: a.view.code, name: 'B' });
  t.after(() => {
    a.disconnect();
    b.disconnect();
  });
  await until(() => a.view.players.length === 2);
  await a.start();
  await until(() => !!b.view.game);
  const p = legalPlacements(a.view.game)[0];
  await a.move({ type: 'place', x: p.x, y: p.y, rotation: p.rotation });
  await until(() => b.view.game.board.length === 2);
  a.disconnect();
  await assert.rejects(a.move({ type: 'action', id: 'pass' }), /Reconnect/);
  const transitions = [];
  const c = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage,
    onChange: (v) => transitions.push(v)
  });
  t.after(() => c.disconnect());
  await c.resume();
  assert.equal(transitions[0].connected, false);
  assert.equal(transitions[0].game.board.length, 2);
  await until(() => c.view.connected);
  assert.equal(c.view.seat, 0);
});

// A corrupt room file is retained for recovery while a different saved lobby remains usable.
test('a damaged record cannot prevent other rooms from starting', async (t) => {
  const f = await fixture(t);
  const a = await f.call('rooms', { mode: 'hg-classic', name: 'Arctic' });
  const code = a.view.code === 'ZZZZZZ' ? 'YYYYYY' : 'ZZZZZZ';
  const corrupt = path.join(f.dataDir, code + '.json');
  await fs.writeFile(corrupt, '{incomplete');
  await f.restart();
  assert.equal((await f.call('rooms/' + code)).status, 503);
  assert.equal(
    (await f.call('rooms/' + a.view.code, null, a.token)).view.players[0].name,
    'Arctic'
  );
  assert.equal(await fs.readFile(corrupt, 'utf8'), '{incomplete');
  assert.equal((await f.call('rooms', { mode: 'tundra-clans', name: 'Winter' })).status, 201);
});

// A transport failure before commit keeps the real host in the lobby; a lost acknowledgement
// after commit can be retried idempotently without removing the new host or losing our credential.
test('lobby departure only clears a seat after confirmed server acknowledgement', async (t) => {
  const f = await fixture(t);
  const storage = new Storage();
  const a = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage });
  const b = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  t.after(() => {
    a.disconnect();
    b.disconnect();
  });
  await a.host({ mode: 'hg-classic', name: 'A' });
  await b.join({ code: a.view.code, name: 'B' });
  await until(() => a.view.players.length === 2);
  const call = a.call.bind(a);
  a.call = async () => {
    throw new Error('test network offline');
  };
  await assert.rejects(a.leave(), /network offline/);
  assert.ok(storage.getItem('tundra.room.v1'));
  assert.equal(a.view.host, true);
  assert.equal(b.view.host, false);
  assert.equal(
    (await f.call('rooms/' + a.view.code, null, a.session.token)).view.players.length,
    2
  );

  a.call = async (...args) => {
    await call(...args);
    throw new Error('test response lost');
  };
  await assert.rejects(a.leave(), /response lost/);
  assert.ok(storage.getItem('tundra.room.v1'));
  await until(() => b.view.host && b.view.players.length === 1);
  a.call = call;
  await a.leave();
  assert.equal(storage.values.size, 0);
  assert.equal(a.view, null);
  const { code, token } = b.session;
  await b.leave();
  assert.equal((await f.call('rooms/' + code + '/leave', {}, token)).left, true);
  assert.equal((await f.call('rooms/' + code + '/leave', {})).status, 401);
});

// A host that starts while the guest is trying to leave keeps both seats in the game.
test('in-progress seats remain recoverable after a departure races with match start', async (t) => {
  const f = await fixture(t);
  const a = await f.call('rooms', { mode: 'hg-classic', name: 'A' });
  const base = 'rooms/' + a.view.code;
  const b = await f.call(base + '/join', { name: 'B' });
  await f.call(base + '/start', { revision: b.view.revision }, a.token);
  assert.equal((await f.call(base + '/leave', {}, b.token)).status, 409);
  const state = await f.call(base, null, b.token);
  assert.equal(state.view.phase, 'playing');
  assert.equal(state.view.players.length, 2);
});

class FallibleStorage extends Storage {
  writable = false;
  setItem(key, value) {
    if (!this.writable) throw new Error('Simulated storage quota');
    super.setItem(key, value);
  }
}

// Failed writes differentiate a new memory-only seat from a saved seat with an older offline
// checkpoint, and a later successful heartbeat persists the current revision without a move.
test('room persistence reports memory-only and stale checkpoints then recovers', async (t) => {
  const f = await fixture(t),
    storage = new FallibleStorage();
  const a = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage,
    tabStorage: new Storage()
  });
  const b = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  t.after(() => {
    a.disconnect();
    b.disconnect();
  });
  await a.host({ mode: 'hg-classic', name: 'A' });
  assert.equal(a.view.persistence, 'memory');
  assert.equal(a.view.savedRevision, null);
  storage.writable = true;
  await until(() => a.view.persistence === 'saved');
  const previous = a.view.savedRevision;
  storage.writable = false;
  await b.join({ code: a.view.code, name: 'B' });
  await until(() => a.view.players.length === 2);
  assert.equal(a.view.persistence, 'checkpoint');
  assert.equal(a.view.savedRevision, previous);
  assert.ok(a.view.revision > previous);
  storage.writable = true;
  await until(() => a.view.persistence === 'saved');
  assert.equal(a.view.savedRevision, a.view.revision);
  await a.start();
  const credential = a.session.token;
  await a.leave();
  assert.equal(a.session.token, credential);
  assert.equal(a.view.phase, 'playing');
  assert.ok(storage.getItem('tundra.room.v1'));
});

// Both creation and joining can commit on the server before the acknowledgement reaches the device.
// Reloading or copying the same pending tab reuses the saved capability; independent people may share names.
test('lost host and join acknowledgements recover the original seats across reloads and tabs', async (t) => {
  const f = await fixture(t);
  const clients = [];
  t.after(() => clients.forEach((client) => client.disconnect()));
  function device(storage, tabStorage) {
    const client = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage, tabStorage });
    clients.push(client);
    return client;
  }
  function dropAcknowledgement(client) {
    const real = client.call.bind(client);
    client.call = async (...args) => {
      await real(...args);
      throw Error('Lost acknowledgement');
    };
  }
  const hostDisk = new Storage(),
    hostTab = new Storage();
  const host = device(hostDisk, hostTab);
  dropAcknowledgement(host);
  await assert.rejects(host.host({ mode: 'hg-classic', name: 'Same' }), /Lost acknowledgement/);
  assert.equal((await fs.readdir(f.dataDir)).length, 1);
  const clonedTab = new Storage();
  clonedTab.values = new Map(hostTab.values);
  const host2 = device(hostDisk, hostTab),
    host3 = device(hostDisk, clonedTab);
  await Promise.all([host2.resume(), host3.resume()]);
  assert.equal(host2.view.code, host3.view.code);
  assert.equal(host2.session.token, host3.session.token);
  assert.equal((await fs.readdir(f.dataDir)).length, 1);
  const guestDisk = new Storage(),
    guestTab = new Storage();
  const guest = device(guestDisk, guestTab);
  dropAcknowledgement(guest);
  await assert.rejects(guest.join({ code: host2.view.code, name: 'Same' }), /Lost acknowledgement/);
  const recoveredGuest = device(guestDisk, guestTab);
  await recoveredGuest.resume();
  assert.equal(recoveredGuest.view.seat, 1);
  assert.equal(recoveredGuest.view.players.length, 2);
  assert.equal(recoveredGuest.view.players[0].name, recoveredGuest.view.players[1].name);
  await until(() => host2.view.players.length === 2);
  await host2.start();
  await until(() => recoveredGuest.view.phase === 'playing');
  const clonedReplay = await f.call(
    'rooms/' + host2.view.code + '/join',
    { name: 'Same' },
    recoveredGuest.session.token
  );
  assert.equal(clonedReplay.status, 200);
  assert.equal(clonedReplay.view.players.length, 2);
});

// Admission requires a recoverable operation before the first POST; session-only browsers can still host.
test('unavailable storage cannot strand a new seat and fresh games use fresh capabilities', async (t) => {
  const f = await fixture(t);
  const disk = new FallibleStorage(),
    tab = new FallibleStorage();
  const client = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    tabStorage: tab
  });
  t.after(() => client.disconnect());
  await assert.rejects(
    client.host({ mode: 'hg-classic', name: 'A' }),
    /Online play needs browser storage/
  );
  assert.deepEqual(await fs.readdir(f.dataDir), []);
  tab.writable = true;
  await client.host({ mode: 'hg-classic', name: 'A' });
  const initial = client.session.token;
  assert.equal(client.view.persistence, 'memory');
  await client.leave();
  await client.host({ mode: 'hg-classic', name: 'A' });
  assert.notEqual(client.session.token, initial);
});

// An authenticated server restored from an older valid backup can supersede an ahead-of-server
// offline checkpoint, reconnect normally and accept the next turn.
test('authenticated reconnect adopts an earlier restored board and resumes regular polling', async (t) => {
  const f = await fixture(t),
    disk = new Storage(),
    messages = [];
  const a = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    onError: (e) => messages.push(e.message)
  });
  const b = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  t.after(() => {
    a.disconnect();
    b.disconnect();
  });
  await a.host({ mode: 'hg-classic', name: 'A' });
  await b.join({ code: a.view.code, name: 'B' });
  await until(() => a.view.players.length === 2);
  await a.start();
  const file = path.join(f.dataDir, a.view.code + '.json');
  const backup = await fs.readFile(file);
  const p = legalPlacements(a.view.game)[0];
  await a.move({ type: 'place', x: p.x, y: p.y, rotation: p.rotation });
  a.disconnect();
  b.disconnect();
  await fs.writeFile(file, backup);
  const oldEndpoint = f.endpoint;
  await f.restart();
  // The fixture uses an ephemeral port per restart. Update the transport location while preserving
  // the exact seat and ahead-of-server checkpoint; a deployed server retains its public URL.
  for (const [key, value] of disk.values)
    disk.values.set(key, value.replace(oldEndpoint, f.endpoint));
  const resumed = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    onError: (e) => messages.push(e.message)
  });
  t.after(() => resumed.disconnect());
  await resumed.resume();
  await until(() => resumed.view.connected && resumed.view.game.board.length === 1);
  assert.ok(messages.some((text) => text.includes('restored an earlier confirmed board')));
  assert.equal(resumed.view.revision, 3);
  await resumed.move({ type: 'place', x: p.x, y: p.y, rotation: p.rotation });
  assert.equal(resumed.view.game.board.length, 2);
});

// Explicit device-only detach frees the slot for a different match without changing the existing
// server board or unrelated local saves. Regular in-game return above continues retaining the seat.
test('explicit local detach leaves the remote game and hotseat data untouched', async (t) => {
  const f = await fixture(t),
    disk = new Storage(),
    tab = new Storage();
  disk.setItem('tundra.local.v1', 'existing-hotseat-save');
  const a = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    tabStorage: tab
  });
  const b = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  t.after(() => {
    a.disconnect();
    b.disconnect();
  });
  await a.host({ mode: 'hg-classic', name: 'A' });
  await b.join({ code: a.view.code, name: 'B' });
  await until(() => a.view.players.length === 2);
  assert.throws(() => a.forgetLocal(), /Reconnect/);
  await a.start();
  const old = a.session,
    revision = a.view.revision;
  a.disconnect();
  a.forgetLocal();
  assert.equal(a.view, null);
  assert.equal(disk.getItem('tundra.local.v1'), 'existing-hotseat-save');
  const remote = await f.call('rooms/' + old.code, null, old.token);
  assert.equal(remote.view.revision, revision);
  assert.equal(remote.view.phase, 'playing');
  await a.host({ mode: 'tundra-clans', name: 'A' });
  assert.notEqual(a.session.token, old.token);
});

// Permanent authenticated seat loss ends polling and allows deliberate local cleanup for a new game.
test('an expired or removed seat is distinguished from a temporary network outage', async (t) => {
  const f = await fixture(t),
    device = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  t.after(() => device.disconnect());
  await device.host({ mode: 'hg-classic', name: 'A' });
  const extra = await f.call('rooms/' + device.view.code + '/join', { name: 'B' });
  await f.call('rooms/' + device.view.code + '/leave', {}, device.session.token);
  await until(() => device.view.terminal === 'seat-lost');
  assert.equal(device.active, false);
  assert.equal(device.view.connected, false);
  device.forgetLocal();
  await device.host({ mode: 'hg-classic', name: 'A' });
  await f.call('rooms/' + device.view.code + '/leave', {}, device.session.token);
  await until(() => device.view.terminal === 'room-gone');
  assert.equal(device.active, false);
  assert.equal(extra.view.players.length, 2);
});

// A background tab may continue showing an old match. Its callbacks cannot reclaim a deliberately
// cleared active slot, nor replace a newly admitted room's credential or checkpoint.
test('stale tab heartbeats cannot reclaim a cleared or superseded room', async (t) => {
  const f = await fixture(t),
    disk = new Storage(),
    tabA = new Storage(),
    oldTab = new Storage();
  const a = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    tabStorage: tabA
  });
  const guest = new RoomClient({ endpoint: f.endpoint, tiles: catalog, storage: new Storage() });
  const old = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    tabStorage: oldTab
  });
  const fresh = new RoomClient({
    endpoint: f.endpoint,
    tiles: catalog,
    storage: disk,
    tabStorage: new Storage()
  });
  t.after(() => [a, guest, old, fresh].forEach((c) => c.disconnect()));
  await a.host({ mode: 'hg-classic', name: 'A' });
  await guest.join({ code: a.view.code, name: 'B' });
  await until(() => a.view.players.length === 2);
  await a.start();
  await old.resume();
  await until(() => old.view.connected);
  assert.equal(old.session.token, a.session.token);
  const position = legalPlacements(a.view.game)[0];
  await a.move({ type: 'place', x: position.x, y: position.y, rotation: position.rotation });
  await until(() => old.view.game.board.length === 2 && old.view.persistence === 'saved');
  a.forgetLocal();
  await until(() => old.view.persistence === 'memory');
  assert.equal(disk.getItem('tundra.room.v1'), undefined);
  await a.host({ mode: 'tundra-clans', name: 'A' });
  const selected = a.session.token;
  const before = old.view;
  await until(() => old.view !== before);
  assert.equal(JSON.parse(disk.getItem('tundra.room.v1')).token, selected);
  await fresh.resume();
  await until(() => fresh.view.connected);
  assert.equal(fresh.session.token, selected);
  assert.equal(fresh.view.mode, 'tundra-clans');
  assert.equal(old.view.mode, 'hg-classic');
});
