export const directions = Object.freeze([[0, -1], [1, 0], [0, 1], [-1, 0]]);
const cardinals = ['N', 'E', 'S', 'W'];
const compiled = new WeakMap();

export function hashText(value) {
  let hash = 2166136261;
  for (let i = 0; i < value.length; i++) {
    hash = Math.imul(hash ^ value.charCodeAt(i), 16777619);
  }
  return hash >>> 0;
}

function slotsFor(keyword) {
  if (keyword === 'CENTER') return [];
  const [side, part] = keyword.split('_');
  const edge = cardinals.indexOf(side);
  if (edge < 0) throw new Error('Invalid terrain edge');
  if (part === undefined) return [0, 1, 2].map(n => edge * 3 + n);
  const position = { LEFT: 0, CENTER: 1, RIVER: 1, RIGHT: 2 }[part];
  if (position === undefined) throw new Error('Invalid terrain slot');
  return [edge * 3 + position];
}

function compileTile(raw) {
  const edges = cardinals.map(side => raw.edges[side]);
  if (!edges.every(e => ['FOREST', 'RIVER', 'GRASS'].includes(e))) {
    throw new Error('Incomplete edges on ' + raw.id);
  }
  const slots = Array.from({length: 12}, () => []);
  const connections = raw.connections.map((source, i) => {
    const localSlots = [...new Set(source.connects.flatMap(slotsFor))];
    for (const slot of localSlots) {
      slots[slot].push(i);
    }
    const original = raw.visual_anchors?.features?.find(a => a.connection_id === source.id);
    const anchor = original ? { x: original.x, y: original.y } : { x: 0.5, y: 0.5 };
    const type = source.type.startsWith('RIVER') ? 'RIVER' : source.type;
    const { fish = 0, mushrooms = 0, menhir = false, animals = [] } = source.assets || {};
    return { id: source.id, type, slots: localSlots, fish, mushrooms, menhir, animals: [...animals], anchor };
  });
  const lake = !!raw.has_lake;
  const lakeFish = lake ? connections.filter(c => c.type === 'RIVER' || c.type === 'LAKE')
    .reduce((n, c) => n + c.fish, 0) : 0;
  return { id: raw.id, deck: raw.deck, edges, connections, slots, lake, lakeFish, special: raw.special || 'NONE' };
}

export function catalogFor(input) {
  const raw = Array.isArray(input) ? input : input?.tiles;
  if (!Array.isArray(raw) || !raw.length) throw new Error('Tile catalog required');
  if (compiled.has(raw)) return compiled.get(raw);
  const list = raw.map(compileTile);
  const byID = new Map(list.map(t => [t.id, t]));
  const starts = list.filter(t => t.deck === 'START');
  if (byID.size !== list.length || starts.length !== 1) throw new Error('Invalid tile catalog');
  const regular = list.filter(t => t.deck === 'REGULAR').map(t => t.id);
  const menhir = list.filter(t => t.deck === 'MENHIR').map(t => t.id);
  // Visual anchors can change between art editions without changing a replay.
  const rules = list.map(t => [t.id, t.deck, t.edges, t.lake, t.special,
    t.connections.map(c => [c.id, c.type, c.slots, c.fish, c.mushrooms, c.menhir, c.animals])]);
  const fingerprint = hashText(JSON.stringify(rules)).toString(16).padStart(8, '0');
  const result = { byID, start: starts[0], regular, menhir, fingerprint };
  compiled.set(raw, result);
  return result;
}

export function shuffledDecks(catalog, seed) {
  let word = hashText(String(seed));
  function random() {
    word = (word + 0x6d2b79f5) >>> 0;
    let n = Math.imul(word ^ (word >>> 15), 1 | word);
    n = (n + Math.imul(n ^ (n >>> 7), 61 | n)) ^ n;
    return ((n ^ (n >>> 14)) >>> 0) / 4294967296;
  }
  function shuffle(ids) {
    const result = [...ids];
    for (let i = result.length - 1; i > 0; i--) {
      const j = Math.floor(random() * (i + 1));
      [result[i], result[j]] = [result[j], result[i]];
    }
    return result;
  }
  return { regular: shuffle(catalog.regular), menhir: shuffle(catalog.menhir) };
}

export function coordinates(x, y) { return x + ',' + y; }

export function placementOptions(board, definition, catalog, firstOnly = false) {
  const occupied = new Map(board.map(t => [coordinates(t.x, t.y), t]));
  const frontier = new Map();
  for (const t of board) {
    for (const [dx, dy] of directions) {
      const x = t.x + dx, y = t.y + dy, key = coordinates(x, y);
      if (!occupied.has(key)) frontier.set(key, { x, y });
    }
  }
  const options = [];
  for (const {x, y} of frontier.values()) {
    const required = directions.map(([dx, dy], dir) => {
      const other = occupied.get(coordinates(x + dx, y + dy));
      if (!other) return null;
      const opposite = (dir + 6 - other.rotation) % 4;
      return catalog.byID.get(other.id).edges[opposite];
    });
    for (let rotation = 0; rotation < 4; rotation++) {
      if (required.every((edge, dir) => edge === null || edge === definition.edges[(dir + 4 - rotation) % 4])) {
        options.push({x, y, rotation});
        if (firstOnly) return options;
      }
    }
  }
  return options;
}
