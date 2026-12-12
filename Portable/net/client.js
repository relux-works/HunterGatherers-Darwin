const SESSION_KEY = 'tundra.room.v1';
const MAX_WAIT = 25_000;

const ADMISSION_LIFETIME = 30 * 24 * 60 * 60 * 1000;

function readSeat(storage, key = SESSION_KEY) {
  try {
    const value = JSON.parse(storage?.getItem(key) || 'null');
    return value && typeof value.endpoint === 'string' && /^[A-Za-z0-9_-]{43}$/.test(value.token)
      ? value
      : null;
  } catch {
    return null;
  }
}

function writeSeat(storage, record, key = SESSION_KEY) {
  if (!storage) return false;
  try {
    storage.setItem(key, JSON.stringify(record));
    return true;
  } catch {
    return false;
  }
}

function checkpointKey(record) {
  // Pre-pointer releases stored the full record at SESSION_KEY.
  return (
    SESSION_KEY +
    '.checkpoint.' +
    (record.id || encodeURIComponent(record.endpoint + '/' + record.code))
  );
}

function activeRecord(storage) {
  const pointer = readSeat(storage);
  if (!pointer) return null;
  const checkpoint = readSeat(storage, checkpointKey(pointer));
  return checkpoint?.token === pointer.token ? checkpoint : pointer;
}

function clearSeat(storage, token, identity) {
  try {
    const active = readSeat(storage);
    if (active?.token === token) storage.removeItem(SESSION_KEY);
    if (identity) {
      const key = checkpointKey(identity);
      if (readSeat(storage, key)?.token === token) storage.removeItem(key);
    }
  } catch {
    /* The server has already released or rejected this seat. */
  }
}

function newCapability() {
  const bytes = globalThis.crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');
}

function baseAddress(value) {
  const url = new URL(value || './', globalThis.location?.href);
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (
    !['http:', 'https:'].includes(url.protocol) ||
    url.username ||
    url.password ||
    (url.protocol === 'http:' && !local && globalThis.location?.origin !== url.origin)
  ) {
    throw new Error('Use an HTTPS game server address.');
  }
  url.search = '';
  url.hash = '';
  return url.href.replace(/\/?$/, '/');
}

async function request(
  base,
  path,
  { token, body, signal, method = body ? 'POST' : 'GET', expected = 'room' } = {}
) {
  const headers = { Accept: 'application/json' };
  if (token) headers.Authorization = 'Bearer ' + token;
  if (body) headers['Content-Type'] = 'application/json';
  const response = await fetch(new URL('api/v1/' + path, base), {
    method,
    headers,
    body: body && JSON.stringify(body),
    signal,
    cache: 'no-store',
    credentials: 'omit',
    redirect: 'error',
    referrerPolicy: 'no-referrer'
  });
  const result = await response.json().catch(() => ({}));
  const valid = expected === 'room' ? result.view || result.left : result[expected];
  if (!response.ok || !valid) {
    const error = new Error(result.error || 'Game server unavailable. Check the server address.');
    error.status = response.status;
    throw error;
  }
  return result;
}

import { applyMove, restoreGame } from '../engine/index.js';

function extendRecord(previous, next, game, tiles) {
  if (!next) return null;
  if (
    previous &&
    game &&
    previous.format === next.format &&
    previous.mode === next.mode &&
    previous.version === next.version &&
    previous.catalog === next.catalog &&
    previous.seed === next.seed &&
    JSON.stringify(previous.players) === JSON.stringify(next.players) &&
    Array.isArray(next.moves) &&
    previous.moves.length <= next.moves.length &&
    previous.moves.every((move, i) => JSON.stringify(move) === JSON.stringify(next.moves[i]))
  ) {
    // A confirmed append normally needs one turn operation, even late in a long match.
    for (const move of next.moves.slice(previous.moves.length)) game = applyMove(game, move);
    return game;
  }
  return restoreGame(next, tiles);
}

export class RoomClient {
  constructor({
    endpoint,
    tiles,
    onChange = () => {},
    onError = () => {},
    storage,
    tabStorage
  } = {}) {
    this.endpoint = endpoint ? baseAddress(endpoint) : null;
    this.tiles = tiles;
    this.onChange = onChange;
    this.onError = onError;
    try {
      this.storage = storage ?? globalThis.localStorage;
    } catch {
      this.storage = null;
    }
    try {
      this.tabStorage = tabStorage ?? globalThis.sessionStorage;
    } catch {
      this.tabStorage = null;
    }
    this.pending = null;
    this.claimedPointer = false;
    this.epoch = null;
    this.view = null;
    this.session = null;
    this.active = false;
    this.savedRevision = null;
    this.generation = 0;
    this.watch = null;
    this.cachedGame = null;
    this.cachedRecord = null;
    this.cachedTurns = -1;
    this.requestBusy = false;
    this.offline = () => {
      this.markDisconnected();
      this.watch?.abort();
    };
  }

  async host({ mode, name }) {
    return this.open('rooms', { mode, name });
  }

  async join({ code, name }) {
    code = String(code).trim().toUpperCase();
    if (!/^[A-Z2-9]{6}$/.test(code)) throw new Error('Enter the six-character room code.');
    return this.open('rooms/' + code + '/join', { name });
  }

  async open(path, body) {
    if (this.session || this.requestBusy) throw new Error('Leave your current room first.');
    const endpoint = this.endpoint || baseAddress();
    const prepare = () => this.prepareAdmission(endpoint, path, body);
    // Browser tabs share an active-seat pointer. The lock covers only its synchronous preparation,
    // so an unresponsive server cannot hold up an independently opened tab.
    const operation = globalThis.navigator?.locks
      ? await globalThis.navigator.locks.request('tundra-room-admission', prepare)
      : prepare();
    return operation ? this.completeAdmission(operation) : this.resume();
  }

  prepareAdmission(endpoint, path, body) {
    const previous = this.pending || readSeat(this.tabStorage) || activeRecord(this.storage);
    if (previous && !previous.pending) {
      if (path === 'rooms/' + previous.code + '/join') return null;
      throw new Error('Leave your current room first.');
    }
    let operation;
    if (previous?.pending && Date.now() - previous.created < ADMISSION_LIFETIME) {
      if (
        previous.endpoint !== endpoint ||
        previous.path !== path ||
        JSON.stringify(previous.body) !== JSON.stringify(body)
      ) {
        throw new Error('Resume your pending room before joining another.');
      }
      operation = previous;
    } else {
      operation = {
        pending: true,
        id: newCapability(),
        endpoint,
        path,
        body,
        token: newCapability(),
        created: Date.now()
      };
    }
    const pointer = readSeat(this.storage);
    const canClaim =
      pointer?.token === operation.token ||
      (!pointer && !this.claimedPointer && !previous?.claimedPointer);
    const durable = canClaim && writeSeat(this.storage, operation);
    this.claimedPointer = durable || operation.claimedPointer === true;
    const tab = writeSeat(this.tabStorage, { ...operation, claimedPointer: this.claimedPointer });
    if (!durable && !tab) {
      throw new Error(
        'Online play needs browser storage to recover your seat. You can play on one device.'
      );
    }
    this.pending = operation;
    return operation;
  }

  async completeAdmission(operation) {
    if (this.requestBusy) throw new Error('Wait for the previous request to be confirmed.');
    this.requestBusy = true;
    try {
      const result = await this.call(operation.endpoint, operation.path, {
        token: operation.token,
        body: operation.body
      });
      if (result.token !== operation.token)
        throw new Error('Server did not confirm the requested seat.');
      this.session = {
        endpoint: operation.endpoint,
        id: operation.id,
        code: result.view.code,
        token: operation.token
      };
      this.pending = null;
      this.accept(result.view);
      this.beginWatching();
      return this.view;
    } catch (error) {
      if ([400, 401, 403, 404, 409, 415, 422].includes(error.status)) {
        this.pending = null;
        clearSeat(this.tabStorage, operation.token);
        clearSeat(this.storage, operation.token);
      }
      throw error;
    } finally {
      this.requestBusy = false;
    }
  }

  async resume() {
    if (this.active) return this.view;
    const durable = activeRecord(this.storage);
    let saved = readSeat(this.tabStorage) || durable;
    if (!saved?.token) return null;
    const endpoint = baseAddress(saved.endpoint);
    if (this.endpoint && this.endpoint !== endpoint) return null;
    this.claimedPointer = saved.claimedPointer === true || durable?.token === saved.token;
    if (saved.pending && durable?.token === saved.token && durable?.last) saved = durable;
    if (saved.pending) {
      if (Date.now() - saved.created >= ADMISSION_LIFETIME) {
        clearSeat(this.tabStorage, saved.token);
        clearSeat(this.storage, saved.token);
        return null;
      }
      this.pending = saved;
      return this.completeAdmission(saved);
    }
    if (!saved.last || !/^[A-Z2-9]{6}$/.test(saved.code)) return null;
    if (durable?.token === saved.token && durable?.last?.revision > saved.last.revision)
      saved = durable;
    this.session = { endpoint, code: saved.code, id: saved.id, token: saved.token };
    this.savedRevision =
      durable?.token === saved.token && Number.isSafeInteger(durable.last?.revision)
        ? durable.last.revision
        : null;
    try {
      this.accept(saved.last, false);
    } catch {
      this.cachedTurns = -1;
      this.cachedGame = null;
      this.cachedRecord = null;
      this.view = null;
    }
    this.beginWatching();
    return this.view;
  }

  async tableRequest(action, expected, options = {}) {
    const session = this.session;
    if (!session || !this.view?.connected) throw new Error('Reconnect to the room first.');
    const data = await request(session.endpoint, 'rooms/' + session.code + '/' + action, {
      ...options,
      token: session.token,
      expected
    });
    if (session !== this.session) throw new Error('The active room changed.');
    return data;
  }

  async start() {
    return this.command('start', {});
  }

  async move(move) {
    return this.command('move', { move });
  }

  async command(command, body) {
    if (!this.session || !this.view?.connected)
      throw new Error('Reconnect to the room before playing.');
    if (this.requestBusy) throw new Error('Wait for the previous move to be confirmed.');
    const session = this.session;
    const epoch = this.epoch;
    this.requestBusy = true;
    try {
      const result = await this.call(session.endpoint, 'rooms/' + session.code + '/' + command, {
        token: session.token,
        body: { ...body, revision: this.view.revision }
      });
      if (this.session === session && (epoch === this.epoch || result.view.epoch === this.epoch))
        this.accept(result.view);
      return this.view;
    } catch (error) {
      if (!error.status && this.session === session) this.markDisconnected();
      throw error;
    } finally {
      this.requestBusy = false;
    }
  }

  async call(endpoint, path, options = {}) {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), MAX_WAIT);
    try {
      return await request(endpoint, path, { ...options, signal: controller.signal });
    } finally {
      clearTimeout(timeout);
    }
  }

  accept(raw, connected = true, authoritative = false) {
    const rollback = this.view && raw.revision < this.view.revision;
    if (rollback && !authoritative) return;
    if (authoritative && (rollback || raw.epoch !== this.epoch)) {
      this.cachedGame = null;
      this.cachedRecord = null;
      this.cachedTurns = -1;
    }
    this.epoch = raw.epoch;
    if (raw.gameRevision !== this.cachedTurns) {
      this.cachedGame = extendRecord(this.cachedRecord, raw.record, this.cachedGame, this.tiles);
      this.cachedRecord = raw.record;
      this.cachedTurns = raw.gameRevision;
    }
    const invite = new URL(this.session.endpoint);
    invite.searchParams.set('room', raw.code);
    const snapshot = { ...this.session, last: raw };
    let pointer = readSeat(this.storage);
    // Only admissions choose the active room. A tab-only seat can claim a newly writable empty
    // slot once. A previously selected seat must never reclaim a slot cleared by another tab.
    if (!pointer && !this.claimedPointer && writeSeat(this.storage, this.session)) {
      pointer = this.session;
      this.claimedPointer = true;
    }
    if (pointer) this.claimedPointer = true;
    writeSeat(this.tabStorage, { ...snapshot, claimedPointer: this.claimedPointer });
    let persistence = 'memory';
    this.savedRevision = null;
    if (pointer?.token === this.session.token) {
      const key = checkpointKey(this.session);
      const prior = readSeat(this.storage, key) || pointer;
      const ahead = prior.last?.epoch === raw.epoch && prior.last.revision > raw.revision;
      if (!ahead && writeSeat(this.storage, snapshot, key)) {
        this.savedRevision = raw.revision;
        persistence = 'saved';
      } else {
        this.savedRevision = Number.isSafeInteger(prior.last?.revision)
          ? prior.last.revision
          : null;
        persistence = this.savedRevision === raw.revision || ahead ? 'saved' : 'checkpoint';
      }
    }
    this.view = {
      code: raw.code,
      tableId: raw.tableId || null,
      memberId: raw.memberId || null,
      voiceAvailable: raw.voiceAvailable === true,
      mode: raw.mode,
      seat: raw.seat,
      players: raw.players,
      connected,
      host: raw.host,
      phase: raw.phase,
      revision: raw.revision,
      persistence,
      recovered: Boolean(authoritative && rollback),
      terminal: null,
      savedRevision: this.savedRevision,
      game: this.cachedGame,
      invite: invite.href
    };
    this.onChange(this.view);
    if (authoritative && rollback)
      this.onError(new Error('The server restored an earlier confirmed board.'));
  }

  markDisconnected() {
    if (this.view?.connected) {
      this.view = { ...this.view, connected: false };
      this.onChange(this.view);
    }
  }

  beginWatching() {
    globalThis.addEventListener?.('offline', this.offline);
    this.active = true;
    const generation = ++this.generation;
    this.poll(generation).catch((error) => {
      if (generation === this.generation) this.onError(error);
    });
  }

  async poll(generation) {
    let delay = 450;
    let first = true;
    while (this.active && generation === this.generation) {
      const { endpoint, code, token } = this.session;
      const after = first ? -1 : this.view.revision;
      const expectedEpoch = this.epoch;
      const expectedRevision = this.view?.revision;
      const controller = new AbortController();
      this.watch = controller;
      const timer = setTimeout(() => controller.abort(), MAX_WAIT);
      try {
        const { view } = await request(endpoint, 'rooms/' + code + '?after=' + after, {
          token,
          signal: controller.signal
        });
        if (generation !== this.generation) return;
        if (this.epoch === expectedEpoch || view.epoch === this.epoch) {
          const fresh =
            this.view?.revision === expectedRevision &&
            (first || view.epoch !== this.epoch || view.revision < after);
          this.accept(view, true, fresh);
        }
        delay = 450;
        first = false;
      } catch (error) {
        if (generation !== this.generation) return;
        this.markDisconnected();
        if (error.status === 401 || error.status === 404) {
          this.active = false;
          if (this.view) {
            this.view = {
              ...this.view,
              connected: false,
              terminal: error.status === 401 ? 'seat-lost' : 'room-gone'
            };
            this.onChange(this.view);
          }
          this.onError(error);
          return;
        }
        first = true;
        await new Promise((resolve) => setTimeout(resolve, delay));
        delay = Math.min(delay * 2, 8_000);
      } finally {
        clearTimeout(timer);
      }
    }
  }

  disconnect() {
    globalThis.removeEventListener?.('offline', this.offline);
    this.active = false;
    this.generation++;
    this.watch?.abort();
    this.markDisconnected();
  }

  async leave() {
    const session = this.session;
    if (!session) return;
    if (this.view?.phase === 'playing') return this.view;
    if (this.requestBusy) throw new Error('Wait for the previous request to be confirmed.');
    if (this.view?.phase !== 'finished') {
      if (globalThis.navigator?.onLine === false)
        throw new Error('Reconnect to the room before leaving.');
      this.requestBusy = true;
      try {
        const result = await this.call(session.endpoint, 'rooms/' + session.code + '/leave', {
          token: session.token,
          body: {}
        });
        if (result.left !== true) throw new Error('The server has not confirmed your departure.');
      } catch (error) {
        if (!error.status) this.markDisconnected();
        throw error;
      } finally {
        this.requestBusy = false;
      }
    }
    this.clearLocalSeat(session.token);
  }

  forgetLocal() {
    if (this.requestBusy) throw new Error('Wait for the previous request to be confirmed.');
    if (this.view?.phase === 'lobby' && !this.view.terminal) {
      throw new Error('Reconnect to the room before leaving.');
    }
    const token = this.session?.token ?? this.pending?.token;
    if (token) this.clearLocalSeat(token);
  }

  clearLocalSeat(token) {
    const identity = this.session || this.pending;
    this.disconnect();
    this.session = null;
    this.pending = null;
    this.view = null;
    this.cachedGame = null;
    this.cachedRecord = null;
    this.cachedTurns = -1;
    this.savedRevision = null;
    this.epoch = null;
    clearSeat(this.tabStorage, token);
    clearSeat(this.storage, token, identity);
    this.claimedPointer = false;
    this.onChange(null);
  }
}
