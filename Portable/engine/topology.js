import { coordinates, directions } from './catalog.js';

class Components {
  constructor(count) { this.parent = Array.from({length: count}, (_, i) => i); }
  root(i) {
    while (this.parent[i] !== i) {
      this.parent[i] = this.parent[this.parent[i]];
      i = this.parent[i];
    }
    return i;
  }
  join(a, b) { this.parent[this.root(b)] = this.root(a); }
}

export function buildTopology(board, catalog) {
  const tilePositions = new Map();
  const nodes = [], tileNodes = [], defs = [];
  for (const [index, tile] of board.entries()) {
    const def = catalog.byID.get(tile.id);
    defs.push(def);
    tilePositions.set(coordinates(tile.x, tile.y), index);
    tileNodes.push(def.connections.map(connection => {
      const id = nodes.length;
      nodes.push({ tile: index, connection, open: connection.slots.length });
      return id;
    }));
  }
  const features = new Components(nodes.length);
  const waters = new Components(nodes.length);
  for (const [index, tile] of board.entries()) {
    const def = defs[index];
    if (def.lake) {
      const arms = tileNodes[index].filter(id => nodes[id].connection.type === 'RIVER');
      for (const id of arms.slice(1)) waters.join(arms[0], id);
    }
    for (const dir of [1, 2]) {
      const [dx, dy] = directions[dir];
      const neighbor = tilePositions.get(coordinates(tile.x + dx, tile.y + dy));
      if (neighbor === undefined) continue;
      const side = (dir + 4 - tile.rotation) % 4;
      const facing = (dir + 6 - board[neighbor].rotation) % 4;
      for (let lane = 0; lane < 3; lane++) {
        // The legacy tile set can describe more than one terrain on an edge slot.
        const opposing = defs[neighbor].slots[facing * 3 + 2 - lane];
        for (const local of def.slots[side * 3 + lane]) {
          const a = tileNodes[index][local];
          for (const opposite of opposing) {
            const b = tileNodes[neighbor][opposite];
            if (nodes[a].connection.type !== nodes[b].connection.type) continue;
            features.join(a, b);
            nodes[a].open--;
            nodes[b].open--;
            if (nodes[a].connection.type === 'RIVER') waters.join(a, b);
          }
        }
      }
    }
  }

  const groups = new Map(), systems = new Map();
  const featureAt = tileNodes.map(() => new Map());
  for (const [id, node] of nodes.entries()) {
    const root = features.root(id);
    const {tile: index, connection: c} = node;
    const def = defs[index], tile = board[index];
    if (!groups.has(root)) {
      groups.set(root, { type: c.type, open: 0, tiles: new Set(), lakes: new Set(),
        fish: 0, mushrooms: 0, menhir: false, wildfire: false, traps: [],
        wildlife: [], occupants: [], system: null });
    }
    const group = groups.get(root);
    featureAt[index].set(c.id, group);
    group.open += node.open;
    group.tiles.add(index);
    group.mushrooms += c.mushrooms;
    group.menhir = group.menhir || c.menhir;
    const occupant = tile.occupant;
    if (occupant?.connection === c.id) group.occupants.push({ ...occupant, tile: index });
    if (c.type === 'GRASSLAND') {
      group.wildfire = group.wildfire || def.special === 'WILDFIRE';
      if (def.special === 'PIT_TRAP') group.traps.push(tile);
      if (c.animals.length && !tile.scavenged?.includes(c.id)) {
        group.wildlife.push({ tile: index, connection: c.id, animals: c.animals });
      }
    }
    if (c.type !== 'RIVER') continue;
    const key = waters.root(id);
    if (!systems.has(key)) systems.set(key, { fish: 0, lakes: new Set(), huts: [] });
    const system = systems.get(key);
    group.system = system;
    if (occupant?.connection === c.id && occupant.role === 'hut') system.huts.push(occupant);
    if (def.lake) {
      group.lakes.add(index);
      system.lakes.add(index);
    } else {
      group.fish += c.fish;
      system.fish += c.fish;
    }
  }
  const lakeFish = lakes => Array.from(lakes).reduce((n, i) => n + defs[i].lakeFish, 0);
  return { groups, systems, featureAt, lakeFish, tilePositions };
}
