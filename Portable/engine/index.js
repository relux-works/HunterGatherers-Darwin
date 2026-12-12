import classic from './packs/hg-classic.js';
import tundra from './packs/tundra-clans.js';
import { catalogFor, placementOptions, shuffledDecks } from './catalog.js';
import { buildTopology } from './topology.js';
import { finalScore, immediateScore, scoreClosures } from './scoring.js';

export const modes = Object.freeze([classic, tundra]);
const contexts = new WeakMap();
const placementCache = new WeakMap();
const topologyCache = new WeakMap();
const roleName = { hunter: 'Hunter', gatherer: 'Gatherer', fisher: 'Fisher', hut: 'Hut' };

function context(state) {
  const result = contexts.get(state);
  if (!result) throw new Error('Uninitialized game. Restore the saved moves first.');
  return result;
}

function topology(state) {
  if (!topologyCache.has(state)) topologyCache.set(state, buildTopology(state.board, context(state).catalog));
  return topologyCache.get(state);
}

export function createGame({mode = 'tundra-clans', players, seed, tiles} = {}) {
  const pack = modes.find(rule => rule.id === mode);
  if (!pack) throw new Error('Unknown game mode');
  if (!Array.isArray(players) || players.length < 2 || players.length > 5) throw new Error('Choose two to five players');
  const prepared = players.map(entry => {
    const name = typeof entry === 'string' ? entry : entry?.name;
    if (typeof name !== 'string' || !name.trim() || name.trim().length > 64) throw new Error('Invalid player name');
    return { name: name.trim(), score: 0, meeples: 5, huts: 3, camp: null };
  });
  if (seed === undefined) seed = crypto.getRandomValues(new Uint32Array(1))[0];
  if (!Number.isSafeInteger(seed) && !(typeof seed === 'string' && seed.length > 0 && seed.length <= 128)) {
    throw new Error('Invalid seed');
  }
  const catalog = catalogFor(tiles);
  const state = {
    mode, version: pack.version, seed, players: prepared, current: 0, phase: 'place',
    board: [{ id: catalog.start.id, x: 0, y: 0, rotation: 0, occupant: null }],
    hand: null, remaining: 0, bonus: false, recallOptions: null, winners: [], events: [], moves: [],
    decks: shuffledDecks(catalog, seed)
  };
  contexts.set(state, { catalog, pack });
  draw(state);
  return state;
}

function draw(state) {
  const catalog = context(state).catalog;
  const deck = state.bonus ? state.decks.menhir : state.decks.regular;
  for (let attempt = 0, count = deck.length; attempt < count; attempt++) {
    const id = deck.shift();
    if (placementOptions(state.board, catalog.byID.get(id), catalog, true).length) {
      state.hand = id;
      state.phase = 'place';
      state.remaining = state.decks.regular.length + (state.bonus ? 0 : 1);
      return;
    }
    deck.push(id);
  }
  if (state.bonus) {
    state.bonus = false;
    state.current = (state.current + 1) % state.players.length;
    draw(state);
  } else {
    finalScore(state, buildTopology(state.board, catalog));
    state.remaining = 0;
  }
}

export function legalPlacements(state) {
  if (state.phase !== 'place' || !state.hand) return [];
  if (!placementCache.has(state)) {
    const {catalog} = context(state);
    const candidates = placementOptions(state.board, catalog.byID.get(state.hand), catalog);
    placementCache.set(state, Object.freeze(candidates.map(Object.freeze)));
  }
  return placementCache.get(state);
}

export function legalActions(state) {
  if (state.phase !== 'action') return [];
  const {catalog} = context(state), graph = topology(state);
  const index = state.board.length - 1, tile = state.board[index], def = catalog.byID.get(tile.id);
  const player = state.players[state.current];
  const options = [], seen = new Set();
  for (const connection of def.connections) {
    const group = graph.featureAt[index].get(connection.id);
    if (seen.has(group) || group.type === 'LAKE') continue;
    seen.add(group);
    const attached = {connection: connection.id, anchor: connection.anchor, x: tile.x, y: tile.y};
    const role = {GRASSLAND:'hunter', FOREST:'gatherer', RIVER:'fisher'}[group.type];
    if (role && player.meeples > 0 && !group.occupants.some(o => o.role !== 'hut')) {
      options.push({ ...attached, id: role + ':' + connection.id, role, label: roleName[role] });
    }
    if (group.system && player.huts > 0 && !group.system.huts.length) {
      options.push({ ...attached, id: 'hut:' + connection.id, role: 'hut', label: roleName.hut });
    }
  }
  if (def.special === 'SHAMAN' && state.recallOptions === null) {
    for (const [i, target] of state.board.entries()) {
      const o = target.occupant;
      if (o && o.player === state.current && o.role !== 'hut') {
        options.push({ id: 'recall:' + i, role: 'recall', target: i, label: 'Recall ' + roleName[o.role],
          x: target.x, y: target.y, anchor: o.anchor, connection: o.connection });
      }
    }
  }
  options.push({ id: 'pass', role: 'pass', label: 'Leave tile empty' });
  return state.recallOptions === null ? options : options.filter(option => state.recallOptions.includes(option.id));
}

function nextState(state, move) {
  const next = {
    ...state,
    board: state.board.map(t => ({...t})),
    players: state.players.map(p => ({...p})),
    decks: { regular: [...state.decks.regular], menhir: [...state.decks.menhir] },
    moves: [...state.moves, move],
    events: []
  };
  contexts.set(next, context(state));
  return next;
}

export function applyMove(state, move) {
  if (!move || typeof move !== 'object') throw new Error('A move is required');
  if (move.type === 'place') {
    if (state.phase !== 'place') throw new Error('Cannot place a tile in this phase');
    const {x, y, rotation} = move;
    if (!legalPlacements(state).some(p => p.x === x && p.y === y && p.rotation === rotation)) {
      throw new Error('Illegal tile placement');
    }
    const next = nextState(state, {type: 'place', x, y, rotation});
    const {catalog} = context(next);
    next.board.push({id: next.hand, x, y, rotation, occupant: null});
    const definition = catalog.byID.get(next.hand);
    next.phase = 'action';
    next.hand = null;
    next.recallOptions = null;
    next.remaining = next.decks.regular.length;
    if (definition.special === 'LOGBOAT' || definition.special === 'HUNTING_TRAP') {
      immediateScore(next, buildTopology(next.board, catalog), definition);
    }
    return next;
  }
  if (move.type !== 'action' || state.phase !== 'action') throw new Error('Cannot perform this action in this phase');
  const option = legalActions(state).find(o => o.id === move.id);
  if (!option) throw new Error('Illegal occupant action');
  const next = nextState(state, {type: 'action', id: option.id});
  const player = next.players[next.current];
  if (option.role === 'recall') {
    next.board[option.target].occupant = null;
    player.meeples++;
    // The Swift saga preserves the placement targets offered before the shaman recall.
    next.recallOptions = legalActions(state).filter(a => a.role !== 'recall').map(a => a.id);
    return next;
  }
  if (option.role !== 'pass') {
    const tile = next.board[next.board.length - 1];
    tile.occupant = { player: next.current, role: option.role, connection: option.connection, anchor: option.anchor };
    if (option.role === 'hut') {
      player.huts--;
      if (context(next).pack.winterCamp && !player.camp) {
        player.camp = {x: tile.x, y: tile.y};
        tile.winterCamp = true;
      }
    } else {
      player.meeples--;
    }
  }
  const closedMenhir = scoreClosures(next, buildTopology(next.board, context(next).catalog));
  const takeBonus = closedMenhir && !next.bonus && next.decks.menhir.length > 0;
  if (!takeBonus) next.current = (next.current + 1) % next.players.length;
  next.bonus = takeBonus;
  next.recallOptions = null;
  draw(next);
  return next;
}

// A saved match contains player intents. Replaying them reconstructs scores, deck and ownership.
export function exportGame(state) {
  return {
    format: 1, mode: state.mode, version: state.version, catalog: context(state).catalog.fingerprint,
    seed: state.seed, players: state.players.map(p => p.name), moves: state.moves.map(m => ({...m}))
  };
}

export function restoreGame(record, tiles) {
  if (typeof record === 'string') {
    if (record.length > 128000) throw new Error('Save exceeds the size limit');
    record = JSON.parse(record);
  }
  if (!record || record.format !== 1 || !modes.some(p => p.id === record.mode && p.version === record.version)) {
    throw new Error('Unsupported game version');
  }
  const catalog = catalogFor(tiles);
  if (record.catalog !== catalog.fingerprint) throw new Error('Save requires a different tile set');
  if (record.seed === undefined || !Array.isArray(record.moves) || record.moves.length > 3 * catalog.byID.size) {
    throw new Error('Invalid match record');
  }
  let state = createGame({mode: record.mode, players: record.players, seed: record.seed, tiles});
  for (const move of record.moves) state = applyMove(state, move);
  return state;
}
