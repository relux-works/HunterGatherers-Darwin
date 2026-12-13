import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { createHash, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { applyMove, createGame, exportGame, restoreGame } from '../engine/index.js';

import { ChatLog, atomicJSON } from './room-chat.mjs';
import { configuredMedia } from './media.mjs';
import { projectGame } from './projection.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const codePattern = /^[A-Z2-9]{6}$/;
const modes = new Set(['tundra-clans', 'hg-classic']);
const ttl = 30 * 24 * 60 * 60 * 1000;
const mime = {
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.html': 'text/html',
  '.json': 'application/json',
  '.webmanifest': 'application/manifest+json',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.avif': 'image/avif',
  '.jpg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
  '.ico': 'image/x-icon',
  '.wasm': 'application/wasm',
  '.txt': 'text/plain'
};

class HTTPError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function nameForSeat(name) {
  if (
    typeof name !== 'string' ||
    name.trim().length === 0 ||
    [...name.trim()].length > 32 ||
    /[\p{Cc}\p{Cf}]/u.test(name)
  ) {
    throw new HTTPError(400, 'Enter a player name of 1–32 characters.');
  }
  return name.trim();
}

function digest(value) {
  return createHash('sha256').update(value).digest('hex');
}

function bearer(req) {
  const value = req.headers.authorization || '';
  if (!/^Bearer [A-Za-z0-9_-]{43}$/.test(value)) {
    throw new HTTPError(401, 'This room requires your original seat.');
  }
  return value.slice(7);
}

function newSeat(name, token, admission) {
  return {
    name: nameForSeat(name),
    key: digest(token),
    id: 'm-' + randomBytes(16).toString('hex'),
    admission
  };
}

async function bodyOf(req) {
  if (req.headers['content-type']?.split(';')[0] !== 'application/json')
    throw new HTTPError(415, 'JSON required.');
  let size = 0;
  const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > 8_192) throw new HTTPError(413, 'Request is too large.');
    chunks.push(chunk);
  }
  try {
    const value = JSON.parse(Buffer.concat(chunks).toString());
    if (value && typeof value === 'object' && !Array.isArray(value)) return value;
  } catch {
    /* Invalid JSON below. */
  }
  throw new HTTPError(400, 'Invalid request.');
}

function reply(res, status, data) {
  if (res.destroyed || res.writableEnded) return;
  res
    .writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store'
    })
    .end(JSON.stringify(data));
}

export function createRoomServer({
  dist,
  dataDir,
  allowedOrigins = [],
  maxRooms = 512,
  pollMs = 12_000,
  gameSeed = () => randomInt(1, 2 ** 31),
  media = configuredMedia()
}) {
  dist = path.resolve(dist);
  dataDir = path.resolve(dataDir);
  fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  const tiles = JSON.parse(fs.readFileSync(path.join(dist, 'data/tiles.json'), 'utf8'));
  const chat = new ChatLog(dataDir);
  const epoch = randomBytes(16).toString('hex');
  const rooms = new Map();
  const games = new Map();
  const presence = new Map();
  const watchers = new Map();
  const budgets = new Map();
  const unavailable = new Set();
  const allow = new Set(['https://appassets.androidplatform.net', ...allowedOrigins]);
  const filename = (code) => path.join(dataDir, code + '.json');
  function member(room, seat) {
    return {
      id: seat.id || 'm-' + digest('member:' + room.tableId + ':' + seat.key).slice(0, 32),
      name: seat.name
    };
  }
  const retiredPattern = /^\.retired-([a-f0-9]{32})\.json$/;
  let cleanupTimer;
  function cleanArchive(id, marker) {
    try {
      chat.remove(id);
      fs.rmSync(marker, { force: true });
    } catch {
      // The rename below already made departure durable. A private marker survives a crash
      // and lets us retry housekeeping without reopening a seat or hiding the new host.
      if (!cleanupTimer) cleanupTimer = setTimeout(sweepRetired, 5_000).unref();
    }
  }
  function sweepRetired() {
    cleanupTimer = null;
    try {
      for (const entry of fs.readdirSync(dataDir)) {
        const match = retiredPattern.exec(entry);
        if (match) cleanArchive(match[1], path.join(dataDir, entry));
      }
    } catch {
      if (!cleanupTimer) cleanupTimer = setTimeout(sweepRetired, 5_000).unref();
    }
  }
  function retire(room) {
    const marker = path.join(dataDir, '.retired-' + room.tableId + '.json');
    try {
      fs.renameSync(filename(room.code), marker);
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
      // A missing active journal is already retired; keep an auxiliary marker if storage permits.
      try {
        atomicJSON(marker, { tableId: room.tableId });
      } catch {
        /* Membership is already absent on disk. */
      }
    }
    rooms.delete(room.code);
    games.delete(room.code);
    for (const seat of room.players) presence.delete(seat.key);
    wake(room.code);
    chat.wake(room.tableId);
    if (media)
      Promise.resolve()
        .then(() => media.close(room.tableId))
        .catch(() => console.warn('LiveKit room cleanup unavailable.'));
    cleanArchive(room.tableId, marker);
  }
  function expired(room, now) {
    if (now - room.updated <= ttl) return false;
    const chatTime = chat.lastActivity(room.tableId);
    return chatTime !== null && now - Math.max(room.updated, chatTime) > ttl;
  }
  for (const entry of fs.readdirSync(dataDir)) {
    const marker = retiredPattern.exec(entry);
    if (marker) {
      if (media)
        Promise.resolve()
          .then(() => media.close(marker[1]))
          .catch(() => console.warn('LiveKit room cleanup unavailable.'));
      cleanArchive(marker[1], path.join(dataDir, entry));
      continue;
    }
    if (!/^[A-Z2-9]{6}\.json$/.test(entry)) continue;
    const code = entry.slice(0, 6);
    try {
      const room = JSON.parse(fs.readFileSync(filename(code), 'utf8'));
      if (
        room.code !== code ||
        room.schema !== 1 ||
        !modes.has(room.mode) ||
        !Number.isSafeInteger(room.updated) ||
        !Number.isSafeInteger(room.revision) ||
        !Number.isSafeInteger(room.gameRevision) ||
        !['lobby', 'playing', 'finished'].includes(room.phase) ||
        !Array.isArray(room.players) ||
        room.players.length < 1 ||
        room.players.length > 5 ||
        !room.players.every(
          (player) =>
            typeof player.name === 'string' &&
            /^[a-f0-9]{64}$/.test(player.key) &&
            (player.id === undefined || /^m-[0-9a-f]{32}$/.test(player.id))
        ) ||
        (room.phase === 'lobby') !== (room.record === null)
      ) {
        throw new Error('Unsupported room record');
      }
      // Earlier saved tables did not carry an incarnation ID. Derive it once, before future membership changes.
      if (room.tableId === undefined)
        room.tableId = digest('legacy:' + code + ':' + room.players[0].key).slice(0, 32);
      if (!/^[0-9a-f]{32}$/.test(room.tableId)) throw Error('Invalid table ID');
      if (expired(room, Date.now())) {
        retire(room);
        continue;
      }
      if (room.record) games.set(code, restoreGame(room.record, tiles));
      rooms.set(code, room);
    } catch {
      // Preserve older or damaged files for their owner; unrelated games can still resume.
      unavailable.add(code);
      console.warn('Room needs recovery from backup:', entry);
    }
  }

  function matchingSeat(req, room) {
    const key = Buffer.from(digest(bearer(req)), 'hex');
    return room
      ? room.players.findIndex((seat) => timingSafeEqual(key, Buffer.from(seat.key, 'hex')))
      : -1;
  }

  function view(r, key, projected = false) {
    const seat = r.players.findIndex((s) => s.key === key);
    if (seat < 0) throw new HTTPError(401, 'This seat has left.');
    return {
      code: r.code,
      tableId: r.tableId,
      memberId: member(r, r.players[seat]).id,
      voiceAvailable: Boolean(media),
      ...(projected ? { projection: projectGame(games.get(r.code), seat) } : {}),
      epoch,
      mode: r.mode,
      revision: r.revision,
      gameRevision: r.gameRevision,
      seat,
      host: seat === 0,
      players: r.players.map((p) => ({
        id: member(r, p).id,
        name: p.name,
        connected: Date.now() - (presence.get(p.key) || 0) < 40_000
      })),
      record: r.record,
      phase: r.phase
    };
  }

  function wake(code) {
    const pending = watchers.get(code);
    if (pending) for (const notify of [...pending]) notify();
  }

  function save(before, updates, game) {
    const next = { ...before, ...updates, updated: Date.now(), revision: before.revision + 1 };
    atomicJSON(filename(next.code), next);
    rooms.set(next.code, next);
    if (game) games.set(next.code, game);
    wake(next.code);
    return next;
  }

  function budget(ip) {
    const now = Date.now();
    const bucket = budgets.get(ip) || { start: now, used: 0 };
    if (now - bucket.start > 60_000) {
      bucket.start = now;
      bucket.used = 0;
    }
    if (++bucket.used > 25)
      throw new HTTPError(429, 'Too many room requests. Try again in one minute.');
    budgets.set(ip, bucket);
  }

  function collect() {
    const now = Date.now();
    for (const [k, v] of budgets) if (now - v.start > 60_000) budgets.delete(k);
    for (const r of rooms.values()) if (expired(r, now)) retire(r);
    for (const [k, last] of presence) if (now - last > 60_000) presence.delete(k);
  }

  async function api(req, res, url) {
    const currentView = (room, key) => view(room, key, url.searchParams.get('projection') === '1');
    const origin = req.headers.origin;
    if (origin) {
      let sender;
      try {
        sender = new URL(origin);
      } catch {
        throw new HTTPError(403, 'Origin not enabled on this game server.');
      }
      if (
        !['https:', 'http:'].includes(sender.protocol) ||
        (sender.host !== req.headers.host && !allow.has(origin))
      ) {
        throw new HTTPError(403, 'Origin not enabled on this game server.');
      }
      res.setHeader('Access-Control-Allow-Origin', origin);
      res.setHeader('Vary', 'Origin');
    }
    if (req.method === 'OPTIONS') {
      res
        .writeHead(204, {
          'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
          'Access-Control-Allow-Headers': 'Authorization, Content-Type',
          'Access-Control-Max-Age': '600'
        })
        .end();
      return;
    }
    if (url.pathname === '/api/v1/media/webhook' && req.method === 'POST' && media) {
      const chunks = [];
      let size = 0;
      for await (const chunk of req) {
        if ((size += chunk.length) > 128 * 1024) throw new HTTPError(413, 'Webhook too large.');
        chunks.push(chunk);
      }
      await media.webhook(
        Buffer.concat(chunks).toString('utf8'),
        req.headers.authorization,
        (table, id) => {
          for (const room of rooms.values())
            if (room.tableId === table) return room.players.some((s) => member(room, s).id === id);
          return false;
        }
      );
      reply(res, 200, { ok: true });
      return;
    }
    const parts = url.pathname.slice('/api/v1/'.length).split('/');
    if (parts[0] !== 'rooms' || parts.length > 3) throw new HTTPError(404, 'Unknown endpoint.');
    const code = parts[1],
      op = parts[2];
    const payload = req.method === 'POST' ? await bodyOf(req) : null;
    const isHost = !code && parts.length === 1 && payload;
    const isJoin = codePattern.test(code || '') && op === 'join' && payload;
    let admissionToken;
    if (isHost || isJoin) {
      admissionToken = bearer(req);
      const key = digest(admissionToken);
      const name = nameForSeat(payload.name);
      const operation = isHost ? 'host' : 'join';
      // The client persists its random capability before sending. A retry or another tab
      // carrying that capability finds the original seat even after restart or match start.
      for (const existing of rooms.values()) {
        const seat = existing.players.find((player) => player.key === key);
        if (!seat) continue;
        if (
          seat.admission !== operation ||
          seat.name !== name ||
          (isHost ? existing.mode !== payload.mode : existing.code !== code)
        ) {
          throw new HTTPError(409, 'This admission belongs to another room request.');
        }
        presence.set(key, Date.now());
        reply(res, 200, { token: admissionToken, view: currentView(existing, key) });
        return;
      }
    }
    if (!code && parts.length === 1 && payload) {
      collect();
      budget(req.socket.remoteAddress);
      if (rooms.size >= maxRooms) throw new HTTPError(503, 'All rooms are occupied. Try later.');
      if (!modes.has(payload.mode)) throw new HTTPError(400, 'Unknown ruleset.');
      const seat = newSeat(payload.name, admissionToken, 'host');
      let newCode;
      do {
        newCode = Array.from({ length: 6 }, () => alphabet[randomInt(alphabet.length)]).join('');
      } while (rooms.has(newCode) || unavailable.has(newCode));
      presence.set(seat.key, Date.now());
      const r = save(
        { revision: 0 },
        {
          schema: 1,
          code: newCode,
          tableId: randomBytes(16).toString('hex'),
          mode: payload.mode,
          players: [seat],
          phase: 'lobby',
          record: null,
          gameRevision: 0
        }
      );
      reply(res, 201, { token: admissionToken, view: currentView(r, seat.key) });
      return;
    }
    if (op === 'join' && payload) budget(req.socket.remoteAddress);
    if (unavailable.has(code))
      throw new HTTPError(503, 'This room needs recovery from the server backup.');
    const r = codePattern.test(code || '') && rooms.get(code);
    if (codePattern.test(code || '') && op === 'leave' && payload) {
      const index = matchingSeat(req, r);
      // A repeated departure has succeeded if this credential no longer holds a seat.
      // This also covers a lost response after the final seat closed the room.
      if (index >= 0) {
        if (r.phase !== 'lobby') throw new HTTPError(409, 'This game has already started.');
        const key = r.players[index].key;
        const remaining = r.players.filter((seat) => seat.key !== key);
        if (remaining.length) {
          save(r, { players: remaining });
          chat.wake(r.tableId);
          media?.remove(r.tableId, member(r, r.players[index]).id);
        } else {
          retire(r);
        }
        presence.delete(key);
      }
      reply(res, 200, { left: true });
      return;
    }
    if (!r) throw new HTTPError(404, 'Room not found. Check the code and server.');
    if (op === 'join' && payload) {
      if (r.phase !== 'lobby' || r.players.length >= 5)
        throw new HTTPError(409, 'This room has started or is full.');
      const seat = newSeat(payload.name, admissionToken, 'join');
      presence.set(seat.key, Date.now());
      const next = save(r, { players: [...r.players, seat] });
      reply(res, 201, { token: admissionToken, view: currentView(next, seat.key) });
      return;
    }
    const seat = matchingSeat(req, r);
    if (seat < 0) throw new HTTPError(401, 'This seat is no longer available.');
    const key = r.players[seat].key;
    presence.set(key, Date.now());
    if (op === 'chat' && req.method === 'GET') {
      const raw = url.searchParams.get('after') ?? '-1';
      if (!/^(?:-1|0|[1-9][0-9]*)$/.test(raw)) throw new HTTPError(400, 'Invalid chat cursor.');
      const after = Number(raw);
      let history = chat.history(r.tableId, after);
      if (after === history.head) {
        await chat.wait(r.tableId, res, pollMs);
        const live = rooms.get(code);
        if (!live || live.tableId !== r.tableId) throw new HTTPError(404, 'Room has closed.');
        if (!live.players.some((p) => p.key === key))
          throw new HTTPError(401, 'This seat has left.');
        history = chat.history(r.tableId, after);
      }
      reply(res, 200, { chat: history });
      return;
    }
    if (op === 'chat' && payload) {
      reply(res, 200, chat.append(r.tableId, member(r, r.players[seat]), payload, games.get(code)));
      return;
    }
    if (op === 'voice' && payload) {
      if (payload.version !== 1) throw new HTTPError(400, 'Unsupported voice protocol.');
      if (!media) throw new HTTPError(503, 'Voice is not configured for this server.');
      const grant = await media.grant(r.tableId, member(r, r.players[seat]));
      if (
        rooms.get(code)?.tableId !== r.tableId ||
        !rooms.get(code).players.some((p) => p.key === key)
      )
        throw new HTTPError(401, 'This seat has left.');
      reply(res, 200, { voice: grant });
      return;
    }
    if (req.method === 'GET' && !op) {
      if (Number(url.searchParams.get('after') ?? -1) === r.revision) {
        const pending = watchers.get(code) || new Set();
        if (pending.size >= 24) throw new HTTPError(429, 'Too many active room connections.');
        watchers.set(code, pending);
        await new Promise((resolve) => {
          const done = () => {
            clearTimeout(timer);
            pending.delete(done);
            res.off('close', done);
            resolve();
          };
          const timer = setTimeout(done, pollMs);
          pending.add(done);
          res.once('close', done);
        });
        if (!pending.size) watchers.delete(code);
      }
      const current = rooms.get(code);
      if (!current) throw new HTTPError(404, 'Room has closed.');
      reply(res, 200, { view: currentView(current, key) });
      return;
    }
    if (!payload || !['start', 'move'].includes(op)) throw new HTTPError(404, 'Unknown endpoint.');
    if (payload.revision !== r.revision)
      throw new HTTPError(409, 'Room has changed. Wait for the latest board.');
    let game;
    if (op === 'start') {
      if (seat !== 0 || r.phase !== 'lobby' || r.players.length < 2)
        throw new HTTPError(409, 'Only the host can start with two or more players.');
      game = createGame({
        mode: r.mode,
        players: r.players.map((p) => p.name),
        seed: gameSeed(),
        tiles
      });
    } else {
      const current = games.get(code);
      if (r.phase !== 'playing' || current?.current !== seat)
        throw new HTTPError(409, 'Wait for your turn.');
      try {
        game = applyMove(current, payload.move);
      } catch {
        throw new HTTPError(422, 'Illegal move. Check the current board.');
      }
    }
    const next = save(
      r,
      {
        record: exportGame(game),
        phase: game.phase === 'finished' ? 'finished' : 'playing',
        gameRevision: r.gameRevision + 1
      },
      game
    );
    reply(res, 200, { view: currentView(next, key) });
  }

  const server = http.createServer(async (req, res) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Referrer-Policy', 'no-referrer');
    try {
      const url = new URL(req.url, 'http://local');
      if (url.pathname.startsWith('/api/v1/')) {
        await api(req, res, url);
        return;
      }
      if (!['GET', 'HEAD'].includes(req.method)) throw new HTTPError(405, 'Unsupported method.');
      const relative = decodeURIComponent(url.pathname).slice(1) || 'index.html';
      const target = path.resolve(dist, relative);
      if (!target.startsWith(dist + path.sep) || relative.split('/').some((s) => s.startsWith('.')))
        throw new HTTPError(404, 'Not found.');
      const stat = fs.statSync(target, { throwIfNoEntry: false });
      if (!stat?.isFile()) throw new HTTPError(404, 'Not found.');
      res.writeHead(200, {
        'Content-Type': mime[path.extname(target)] || 'application/octet-stream',
        'Content-Length': stat.size,
        'Cache-Control': 'no-cache'
      });
      if (req.method === 'HEAD') res.end();
      else
        fs.createReadStream(target)
          .on('error', () => res.destroy())
          .pipe(res);
    } catch (e) {
      if (!e.status) console.error('Game server request failed:', e.name, e.code || '');
      reply(res, e.status || 500, {
        error: e.status ? e.message : 'Server could not complete the request.'
      });
    }
  });
  server.on('close', () => clearTimeout(cleanupTimer));
  server.requestTimeout = 30_000;
  server.headersTimeout = 10_000;
  return server;
}

export function listen(defaultDist, defaultData) {
  const dist = process.env.DIST_DIR || defaultDist;
  const dataDir = process.env.ROOM_DATA_DIR || defaultData;
  const port = Number(process.env.PORT ?? 8080);
  const host = process.env.HOST || '127.0.0.1';
  const server = createRoomServer({
    dist,
    dataDir,
    allowedOrigins: (process.env.ALLOWED_ORIGINS || '').split(',').filter(Boolean)
  });
  server.listen(port, host, () => {
    console.log('Tundra Clans on http://' + host + ':' + server.address().port);
  });
  return server;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  listen(
    path.join(here, '../../.temp/portable-dist'),
    path.join(here, '../../.temp/portable-rooms')
  );
}
