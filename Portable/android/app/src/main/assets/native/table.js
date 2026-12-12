// Trusted, bundled entry for the Android runtime. Native rendering consumes a
// projection; game legality, scoring, shuffle and replay stay in the shared engine.
import { createGame, applyMove, restoreGame, exportGame, legalPlacements, legalActions } from 'engine/index.js';

const tables = new Map();
const decks = new Map();
globalThis.nativeCatalog = (deck, tiles) => { decks.set(deck, tiles); };
globalThis.nativeTable = (lane, command, argument) => {
  let state = tables.get(lane);
  if (command === 'create') {
    state = createGame({ ...argument, tiles: decks.get(argument.deck) });
  } else if (command === 'restore') {
    state = restoreGame(argument.record, decks.get(argument.deck));
  } else if (command === 'move') {
    state = applyMove(state, argument);
  } else {
    throw new Error('Unsupported native table command');
  }
  tables.set(lane, state);
  return JSON.stringify({
    mode: state.mode, version: state.version, current: state.current, phase: state.phase,
    hand: state.hand, remaining: state.remaining, bonus: state.bonus,
    board: state.board, players: state.players, winners: state.winners, events: state.events,
    placements: legalPlacements(state), actions: legalActions(state), record: exportGame(state)
  });
};
