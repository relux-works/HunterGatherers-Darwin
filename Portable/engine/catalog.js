export const directions = Object.freeze([[0, -1], [1, 0], [0, 1], [-1, 0]]);
const cardinals = ['N', 'E', 'S', 'W'];
const compiled = new WeakMap();

export function hashText(value) {
  // Multiply by the FNV-1a prime 0x01000193 in two 16-bit limbs. All intermediate
  // products stay exact, including on older WebViews while their hot loops compile.
  let high = 0x811c, low = 0x9dc5;
  for (let i = 0; i < value.length; i++) {
    low ^= value.charCodeAt(i);
    const product = low * 403;
    high = (high * 403 + low * 256 + Math.floor(product / 65536)) % 65536;
    low = product % 65536;
  }
  return high * 65536 + low;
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

// Use exact unsigned Number arithmetic for Mulberry32. Limiting bitwise inputs to
// 16 bits avoids legacy WebView conversions of words above the signed 32-bit limit.
const limb = 65536, width = 4294967296;

function xorWords(a, b) {
  return (Math.floor(a / limb) ^ Math.floor(b / limb)) * limb + ((a % limb) ^ (b % limb));
}

function orLowBits(value, bits) {
  const low = value % limb;
  return value - low + (low | bits);
}

function multiplyWords(a, b) {
  const lowA = a % limb, lowB = b % limb, product = lowA * lowB;
  const high = Math.floor(product / limb) + Math.floor(a / limb) * lowB + lowA * Math.floor(b / limb);
  return (high % limb) * limb + product % limb;
}

export function shuffledDecks(catalog, seed) {
  let word = hashText(String(seed));
  function nextIndex(size) {
    word = (word + 0x6d2b79f5) % width;
    let n = multiplyWords(xorWords(word, Math.floor(word / 32768)), orLowBits(word, 1));
    const product = multiplyWords(xorWords(n, Math.floor(n / 128)), orLowBits(n, 61));
    n = xorWords((n + product) % width, n);
    return Math.floor(xorWords(n, Math.floor(n / 16384)) * size / width);
  }
  function shuffle(ids) {
    const result = [...ids];
    for (let i = result.length - 1; i > 0; i--) {
      const j = nextIndex(i + 1);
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
