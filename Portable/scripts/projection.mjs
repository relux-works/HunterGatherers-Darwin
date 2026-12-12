import { legalActions, legalPlacements } from '../engine/index.js';

// Native renderers receive the same public board and choices the authoritative engine produced.
export function projectGame(game, seat) {
  if (!game) return null;
  const mine = game.current === seat && game.phase !== 'finished';
  return {
    version: 1,
    mode: game.mode,
    rulesetVersion: game.version,
    board: game.board,
    players: game.players,
    current: game.current,
    phase: game.phase,
    hand: game.hand,
    remaining: game.remaining,
    winners: game.winners,
    events: game.events,
    legalPlacements: mine && game.phase === 'place' ? legalPlacements(game) : [],
    legalActions: mine && game.phase === 'action' ? legalActions(game) : []
  };
}
