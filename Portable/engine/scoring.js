import { coordinates, directions } from './catalog.js';

function majority(occupants) {
  const totals = new Map();
  for (const {player} of occupants) totals.set(player, (totals.get(player) || 0) + 1);
  const maximum = Math.max(0, ...totals.values());
  return Array.from(totals.keys()).filter(player => totals.get(player) === maximum);
}

function award(state, players, points, reason) {
  if (!points || !players.length) return;
  for (const player of players) state.players[player].score += points;
  state.events.push({reason, points, players: [...players]});
}

const nearby = (a, b) => Math.abs(a.x - b.x) <= 1 && Math.abs(a.y - b.y) <= 1;

// Tigers take ordinary deer before those whose value is doubled by a pit trap.
export function grasslandPoints(wildlife, board, traps, wildfire) {
  let total = 0, tigers = 0, deer = 0, doubledDeer = 0;
  for (const entry of wildlife) {
    const doubled = traps.some(trap => nearby(board[entry.tile], trap));
    const weight = doubled ? 2 : 1;
    for (const animal of entry.animals) {
      switch (animal) {
        case 'TIGER': tigers++; break;
        case 'MAMMOTH': total += 3 * weight; break;
        case 'AUROCHS': total += 2 * weight; break;
        case 'DEER': if (doubled) doubledDeer++; else deer++; break;
      }
    }
  }
  if (wildfire) tigers = 0;
  return total + Math.max(0, deer - tigers) + 2 * Math.max(0, doubledDeer - Math.max(0, tigers - deer));
}

export function immediateScore(state, topology, definition) {
  const index = state.board.length - 1;
  const features = new Set(topology.featureAt[index].values());
  if (definition.special === 'LOGBOAT') {
    const lakes = new Set();
    for (const group of features) {
      if (group.system) for (const id of group.system.lakes) lakes.add(id);
    }
    award(state, [state.current], 2 * lakes.size, 'logboat');
  } else if (definition.special === 'HUNTING_TRAP') {
    for (const group of features) {
      if (group.type !== 'GRASSLAND') continue;
      const local = group.wildlife.filter(e => nearby(state.board[index], state.board[e.tile]));
      award(state, [state.current], grasslandPoints(local, state.board, [], false), 'hunting-trap');
      for (const {tile, connection} of local) {
        state.board[tile].scavenged = [...(state.board[tile].scavenged || []), connection];
      }
    }
  }
}

export function scoreClosures(state, topology) {
  let bonus = false;
  const touched = new Set(topology.featureAt[state.board.length - 1].values());
  for (const feature of touched) {
    if (feature.open > 0 || !['FOREST', 'RIVER'].includes(feature.type)) continue;
    if (feature.type === 'FOREST' && feature.menhir) bonus = true;
    const tribes = feature.occupants.filter(o => o.role !== 'hut');
    const points = feature.type === 'FOREST' ? feature.tiles.size * 2 + feature.mushrooms * 3
      : feature.tiles.size + feature.fish + topology.lakeFish(feature.lakes);
    award(state, majority(tribes), points, feature.type.toLowerCase());
    for (const occupant of tribes) {
      state.players[occupant.player].meeples++;
      state.board[occupant.tile].occupant = null;
    }
  }
  return bonus;
}

export function finalScore(state, topology) {
  for (const system of topology.systems.values()) {
    award(state, majority(system.huts), system.fish + topology.lakeFish(system.lakes), 'water-system');
  }
  for (const group of topology.groups.values()) {
    if (group.type === 'GRASSLAND') {
      const points = grasslandPoints(group.wildlife, state.board, group.traps, group.wildfire);
      award(state, majority(group.occupants), points, 'grassland');
    }
  }
  for (const [i, player] of state.players.entries()) {
    if (player.camp) {
      const neighbors = directions.filter(([dx, dy]) =>
        topology.tilePositions.has(coordinates(player.camp.x + dx, player.camp.y + dy)));
      award(state, [i], neighbors.length, 'winter-camp');
    }
    player.meeples = 5;
    player.huts = 3;
  }
  for (const t of state.board) t.occupant = null;
  const highest = Math.max(...state.players.map(p => p.score));
  state.winners = state.players.flatMap((p, i) => p.score === highest ? [i] : []);
  state.hand = null;
  state.phase = 'finished';
}
