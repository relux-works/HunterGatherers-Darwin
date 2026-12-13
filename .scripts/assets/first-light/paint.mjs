import { glyph } from './glyphs.mjs';

const sides = 'NESW';
const cap = 'M5 -2 C12 9 10 14 19 18 C24 20 24 28 36 29 Q45 37 53 33 C64 36 69 25 77 25 Q89 17 95 -2Z';
const bridge =
  'M5 -2 Q13 12 23 22 C39 35 31 48 32 58 Q29 80 6 102 L94 102 C81 88 71 74 68 58 C64 43 75 28 84 19 Q91 10 95 -2Z';
const corner =
  'M5 -2 C8 13 19 17 22 29 Q25 40 37 44 C45 47 44 61 58 66 Q72 74 76 81 Q88 88 102 95 L102 -2Z';
const field = 'M-2 -2H102V102H-2Z';
const lakeOutline =
  'M48 34C54 31 61 34 63 39S71 44 68 50Q70 58 63 60C58 66 48 69 41 65Q30 64 30 55C25 49 32 40 38 39Q41 35 48 34Z';
const n = (v) => Number(v.toFixed(2));
const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
const point = (p) => p.map(n).join(' ');
function rng(id) {
  let h = 2166136261;
  for (const c of id) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
  return () => (h = (Math.imul(h, 1664525) + 1013904223) >>> 0) / 4294967296;
}

function rotate(p, side) {
  for (let i = 0; i < side; i++) p = [100 - p[1], p[0]];
  return p;
}
function slot(token, inset = 0) {
  if (token === 'CENTER') return [50, 50];
  const [side, lane] = token.split('_');
  if (!sides.includes(side) || (lane && !['LEFT', 'RIGHT', 'RIVER', 'CENTER'].includes(lane)))
    throw Error('Unknown First Light port ' + token);
  return rotate([lane === 'LEFT' ? 18 : lane === 'RIGHT' ? 82 : 50, inset], sides.indexOf(side));
}
function forest(tile, connection) {
  const edges = connection.connects
    .filter((s) => tile.edges[s] === 'FOREST')
    .map((s) => sides.indexOf(s));
  if (edges.length === 4) return '<path d="' + field + '"/>';
  const angle =
    edges.length === 2 && (edges[0] + 1) % 4 !== edges[1] && (edges[1] + 1) % 4 === edges[0]
      ? edges[1]
      : edges[0];
  const outline = edges.length === 1 ? cap : Math.abs(edges[0] - edges[1]) === 2 ? bridge : corner;
  if (!edges.length || edges.length > 2) throw Error('Unsupported forest on ' + tile.id);
  let region = '<path transform="rotate(' + angle * 90 + ' 50 50)" d="' + outline + '"/>';
  // One historical tile has both grassland and forest attached to the same grass edges.
  for (const side of connection.connects.filter((s) => tile.edges[s] === 'GRASS')) {
    const destination = desiredAnchor(tile, connection);
    const start = slot(side, -1),
      inner = slot(side, 17);
    const dx = destination[0] - start[0],
      dy = destination[1] - start[1],
      length = Math.hypot(dx, dy);
    const nx = (-dy / length) * 2.7,
      ny = (dx / length) * 2.7;
    region +=
      '<path d="M' +
      point([start[0] + nx, start[1] + ny]) +
      ' Q' +
      point([inner[0] + nx, inner[1] + ny]) +
      ' ' +
      point([destination[0] + nx, destination[1] + ny]) +
      ' L' +
      point([destination[0] - nx, destination[1] - ny]) +
      ' Q' +
      point([inner[0] - nx, inner[1] - ny]) +
      ' ' +
      point([start[0] - nx, start[1] - ny]) +
      'Z"/>';
  }
  return region;
}

function desiredAnchor(tile, c) {
  const painted = tile.visual_anchors.features.find((a) => a.connection_id === c.id);
  if (painted) return [painted.x * 100, painted.y * 100];
  if (c.type === 'LAKE') return [50, 50];
  const ports = c.connects.map((s) => slot(s, 12));
  if (!ports.length) return [50, 50];
  const mean = [0, 1].map((i) => ports.reduce((sum, p) => sum + p[i], 0) / ports.length);
  if (
    c.type === 'RIVER_SEGMENT' &&
    ports.length === 2 &&
    ports[0][0] !== ports[1][0] &&
    ports[0][1] !== ports[1][1]
  ) {
    return mean.map((v) => 50 + (v - 50) * 0.8);
  }
  return mean.map((v) => clamp(50 + (v - 50) * 0.85, 15, 85));
}

// A smooth interpolating curve touches the actual edge port perpendicularly.
// Segments end at a lake only when the catalog contains that independent feature.
function waterway(tile, c, r) {
  const ends = c.connects.map((s) => slot(s));
  const inner = c.connects.map((s) => slot(s, 14));
  const lake = tile.connections.some((f) => f.type === 'LAKE');
  const bend = (r() - 0.5) * 12;
  if (ends.length === 1) {
    const center = lake ? [50, 50] : [58, 27];
    const via = rotate([54 + bend, 32], sides.indexOf(c.connects[0][0]));
    return 'M' + point(ends[0]) + ' C' + point(inner[0]) + ' ' + point(via) + ' ' + point(center);
  }
  const a = desiredAnchor(tile, c);
  const mid = [a[0] + bend, a[1] + (r() - 0.5) * 5];
  const delta = [ends[1][0] - ends[0][0], ends[1][1] - ends[0][1]];
  const length = Math.hypot(...delta);
  const tangent = delta.map((v) => (v / length) * 14);
  return (
    'M' +
    point(ends[0]) +
    ' C' +
    point(inner[0]) +
    ' ' +
    point(mid.map((v, i) => v - tangent[i])) +
    ' ' +
    point(mid) +
    ' S' +
    point(inner[1]) +
    ' ' +
    point(ends[1])
  );
}

function pine(x, y, h, tone) {
  const dark = ['#2b5142', '#355647', '#2b493e'][tone],
    light = ['#97ab78', '#a7b57a', '#8eaa7a'][tone];
  return (
    '<g transform="translate(' +
    point([x, y]) +
    ') scale(' +
    n(h / 13) +
    ')"><path d="m0 1-3-.2-3-1 6-1Z" fill="#354839" opacity=".5"/><path d="m0-14 3 6-1-.3 2.4 4.1-1.6-.4 2.1 3.8L.7-.5v2H-.7v-2l-4.1-.6 2-3.1-1.5.4 2.2-4.4-1.3.4Z" fill="' +
    dark +
    '"/><path d="m0-13-1.6 5.2L0-8.5l-2.6 4.1 2.3-.8-3.2 3.3 3.4-.8 1.4-1-1.4.2L1-6l-1.5 1L.6-9l-1 .7Z" fill="' +
    light +
    '"/></g>'
  );
}

function landscape(r, woods) {
  const light = ['#dcaa62', '#dca967', '#d7a660'][Math.floor(r() * 3)];
  let svg = '<rect width="100" height="100" fill="#e1bb79"/>';
  // Long cut contours follow low rolling banks; fine paired strokes read as dry sedge at full zoom.
  let phase = r() * 6;
  for (let j = -2; j < 10; j++) {
    const pos = j * 14 + r() * 5;
    const wave = (x) => pos + 5 * Math.sin(x / 34 + phase) + 2 * Math.sin(x / 14 + j);
    let wavepath = '';
    for (let x = -8; x <= 108; x += 4) wavepath += (x === -8 ? 'M' : 'L') + point([x, wave(x)]);
    svg +=
      '<path d="' +
      wavepath +
      'l8 3Q52 ' +
      n(pos + 15) +
      ' -8 ' +
      n(wave(0) + 3) +
      'Z" fill="' +
      (j % 3 === 0 ? '#ead095' : light) +
      '" opacity=".42"/>';
  }
  for (let i = 0; i < 130; i++) {
    const x = r() * 99,
      y = r() * 100,
      k = 1 + r() * 3;
    if (i % 4 === 0)
      svg +=
        '<path d="m' +
        point([x, y]) +
        '-.7-1.7m.7 1.7 1.4-2.7m-1.1 2.7 2.1-1.1" fill="none" stroke="#907246" stroke-width=".34" opacity=".71"/>';
    else
      svg +=
        '<path d="m' +
        point([x, y]) +
        'q' +
        n(k * 0.4) +
        ' -.6 ' +
        n(k) +
        ' -.4" fill="none" stroke="' +
        (i % 2 ? '#f7dca0' : '#b38b51') +
        '" stroke-width="' +
        n(0.22 + r() * 0.19) +
        '"/>';
  }
  // Small outcrops have cast shadows and warm eastern faces.
  for (let i = 0; i < 8; i++) {
    const x = r() * 98,
      y = r() * 100,
      s = 0.4 + r() * 0.7;
    svg +=
      '<g transform="translate(' +
      point([x, y]) +
      ') scale(' +
      n(s) +
      ')"><path d="m-2 .4 2-1.6 1.4.3L3 1l-1.5.6Z" fill="#ac9063"/><path d="M-1.8.4 0-1.3l1.2.3-.4 1Z" fill="#f3d9a1"/></g>';
  }
  if (!woods) return svg;
  svg +=
    '<g fill="#9b9f62" stroke="#8c915e" stroke-width="2.4">' +
    woods +
    '</g><g clip-path="url(#wood)"><rect width="100" height="100" fill="#678064"/>';
  for (let y = -1; y < 113; y += 6.8) {
    for (let x = -5; x < 108; x += 7) {
      const px = x + r() * 5,
        py = y + r() * 3,
        h = 7 + r() * 8;
      svg += pine(px, py, h, Math.floor(r() * 3));
    }
  }
  return svg + '</g>';
}

function paintWater(tile, riversDrawn) {
  let out = '';
  const rivers = tile.connections.filter((c) => c.type === 'RIVER_SEGMENT');
  const lake = tile.connections.some((c) => c.type === 'LAKE');
  const geometry = rivers;
  const layers = [
    ['#b19364', 13.5],
    ['#f5dfac', 11.9],
    ['#3c726e', 10.3],
    ['#659f99', 8]
  ];
  const stroke = (d, color, width) =>
    '<path d="' +
    d +
    '" stroke="' +
    color +
    '" stroke-width="' +
    width +
    '" fill="none" stroke-linecap="round"/>';
  const sea = (d) => layers.map(([color, width]) => stroke(d, color, width)).join('');
  if (!lake && rivers.length > 1) {
    out += sea(riversDrawn[0]) + sea(riversDrawn[1]);
    // The upper channel crosses on a stone shelf. Unconnected channels survive the crossing.
    out +=
      '<path d="m41 55 3-4 3.4.4 1.1 3-2.6.1-1.6 1.6Zm12.2-8.6 3.4-3.1 2.8 1.1 1.2 2-3.2-.3-1.4 1.6Z" fill="#857c60"/><path d="m42 54.3 2-2.7 2 .3-1.3 1.5Zm12.5-8.1 2.2-2 2.3.8-2.1.25Z" fill="#ecd49c"/><path d="M46 57q1.5-.3 2.1 1.3m.6-1.9q1 .7 1.3 3m.8-3.9q1 .7 1.8 2m.35-1.9q.8.2 1.3 1m-7 3.9q2 1.9 5.2 1.1" stroke="#e0e9ce" stroke-width=".8" fill="none" stroke-linecap="round"/>';
  } else
    for (const [color, width] of layers) for (const d of riversDrawn) out += stroke(d, color, width);
  if (lake) {
    out +=
      '<path d="' +
      lakeOutline +
      '" fill="#629e99"/><path d="M37 39q6-5 12-4m9 27q7-2 8-7m-32-3q-2-4 0-7" fill="none" stroke="#a9cbb7" stroke-width="1.25" stroke-linecap="round"/>';
  }
  for (const [i, d] of riversDrawn.entries()) {
    const s = geometry[i].connects[0][0],
      angle = sides.indexOf(s) * 90;
    // Alternating off-axis V ripples around a little rock, with no center stripe.
    out +=
      '<g transform="rotate(' +
      angle +
      ' 50 50)"><path d="m47.3 6q.7 2 2.3 3.2m3-4.9q-.6 2-1.2 2.6m-2.5 5.3q.7 1.8 2.1 2.5" fill="none" stroke="#c1dfce" stroke-width=".72" stroke-linecap="round"/><path d="m47.2 5.8 1.1-.9.9.9-1 1Z" fill="#638879"/></g>';
  }
  return out;
}

function symbols(c) {
  const a = c.assets;
  return [
    ...a.animals,
    ...Array(a.mushrooms).fill('MUSHROOM'),
    ...(a.menhir ? ['STONE'] : []),
    ...Array(a.fish).fill('FISH')
  ];
}
function markers(tile, scene) {
  let out = '';
  for (const c of tile.connections) {
    const a = scene[c.id],
      items = symbols(c);
    out += '<g data-feature="' + c.id + '">';
    const x = a.x * 100,
      y = a.y * 100;
    const water = c.type === 'LAKE' || c.type === 'RIVER_SEGMENT';
    const width = water
      ? items.length > 3
        ? 8.2
        : items.length > 1
          ? 10
          : 14
      : items.length > 2
        ? 15.7
        : items.length === 2
          ? 18
          : 24;
    let pattern =
      items.length === 1
        ? [[0, 0]]
        : items.length === 2
          ? [
              [-4.5, -5.9],
              [4.5, 5.9]
            ]
          : [
              [-6, -6.8],
              [6, -0.4],
              [-4.5, 7]
            ];
    if (water && items.length > 3) {
      // Two compact schools, with at most five actual fish per school. Their count
      // remains readable when the square turns upside down.
      const first = Math.min(5, Math.ceil(items.length / 2)),
        second = items.length - first;
      const school = [
        [-1, -8.4],
        [2, -4.2],
        [-1, 0],
        [2, 4.2],
        [-1, 8.4]
      ];
      pattern = [
        ...school.slice(0, first).map(([dx, dy]) => [dx - 5, dy]),
        ...school.slice(0, second).map(([dx, dy]) => [dx + 5, dy + 1])
      ];
    }
    for (let i = 0; i < items.length; i++) {
      const shift = pattern[i % pattern.length];
      out += glyph(
        items[i],
        clamp(x + shift[0], width * 0.51, 100 - width * 0.51),
        clamp(y + shift[1], 8, 92),
        width,
        Boolean(i % 2)
      );
    }

    out += '</g>';
  }
  if (tile.special !== 'NONE') {
    out +=
      '<g transform="translate(4 5) scale(.86)"><path d="M0 0h24v13l-12 5L0 13Z" stroke="#8a603e" fill="#f1d594" stroke-width=".7"/></g>' +
      glyph(tile.special, 14.3, 12.5, 16);
  }
  return out;
}

function plate(tile) {
  const woods = tile.connections
    .filter((c) => c.type === 'FOREST')
    .map((c) => ({ id: c.id, shape: forest(tile, c) }));
  const rivers = tile.connections
    .filter((c) => c.type === 'RIVER_SEGMENT')
    .map((c) => ({ id: c.id, d: waterway(tile, c, rng('water/' + tile.id + '/' + c.id)) }));
  const lake = tile.connections.find((c) => c.type === 'LAKE');
  return { woods, rivers, lake };
}
export function terrainMask(tile) {
  const { woods, rivers, lake } = plate(tile);
  const ink = (id) => 'rgb(' + (id + 1) * 20 + ',0,0)';
  return (
    '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><rect width="100" height="100" fill="black"/>' +
    woods.map((f) => '<g fill="' + ink(f.id) + '">' + f.shape + '</g>').join('') +
    rivers
      .map(
        (f) =>
          '<path d="' +
          f.d +
          '" fill="none" stroke="' +
          ink(f.id) +
          '" stroke-width="10.3" stroke-linecap="round"/>'
      )
      .join('') +
    (lake ? '<path d="' + lakeOutline + '" fill="' + ink(lake.id) + '"/>' : '') +
    '</svg>'
  );
}

function anchorMap(tile, mask) {
  const size = 100,
    pixel = (x, y) => clamp(Math.round(y), 0, 99) * size + clamp(Math.round(x), 0, 99);
  const grass = new Int16Array(mask.length).fill(-1);
  let region = 0;
  for (let i = 0; i < grass.length; i++) {
    if (mask[i] !== 0 || grass[i] !== -1) continue;
    const queue = [i];
    grass[i] = region;
    for (let k = 0; k < queue.length; k++) {
      const n = queue[k],
        x = n % size,
        y = Math.floor(n / size);
      for (const [px, py] of [
        [x - 1, y],
        [x + 1, y],
        [x, y - 1],
        [x, y + 1]
      ]) {
        if (px < 0 || py < 0 || px >= size || py >= size) continue;
        const q = py * size + px;
        if (!mask[q] && grass[q] === -1) {
          grass[q] = region;
          queue.push(q);
        }
      }
    }
    region++;
  }
  const anchors = {};
  for (const c of tile.connections) {
    const grassland = c.type === 'GRASSLAND',
      regions = new Set();
    if (grassland)
      for (const token of c.connects) {
        const samples = token.includes('_') ? [token] : [token + '_LEFT', token, token + '_RIGHT'];
        for (const s of samples) {
          const [x, y] = slot(s, 3),
            label = grass[pixel(x, y)];
          if (label >= 0) regions.add(label);
        }
      }
    const inside = (x, y) =>
      x >= 0 &&
      y >= 0 &&
      x <= 99 &&
      y <= 99 &&
      (grassland ? regions.has(grass[pixel(x, y)]) : mask[pixel(x, y)] === c.id + 1);
    const target = desiredAnchor(tile, c),
      count = symbols(c).length;
    const w = grassland || c.type === 'FOREST' ? (count > 1 ? 14 : 11) : c.type === 'LAKE' ? 11 : 3.2;
    const h = grassland || c.type === 'FOREST' ? (count > 1 ? 12 : 8.5) : c.type === 'LAKE' ? 8 : 3.2;
    let best,
      score = Infinity;
    for (let y = 10; y <= 90; y += 2)
      for (let x = 10; x <= 90; x += 2) {
        if (!inside(x, y)) continue;
        let misses = 0;
        for (const dx of [-w, 0, w]) for (const dy of [-h, 0, h]) if (!inside(x + dx, y + dy)) misses++;
        const special = tile.special !== 'NONE' && x < 31 && y < 26 ? 100 : 0;
        const value = misses * 90 + Math.hypot(x - target[0], y - target[1]) + special;
        if (value < score) {
          score = value;
          best = { x: x / 100, y: y / 100 };
        }
      }
    if (!best) throw Error('Missing visible feature ' + tile.id + '/' + c.id);
    anchors[c.id] = best;
  }
  return anchors;
}

export function paint(tile, mask) {
  const { woods, rivers } = plate(tile);
  const forestShape = woods.map((f) => f.shape).join('');
  const anchors = anchorMap(tile, mask);
  const content =
    '<defs><clipPath id="wood">' +
    forestShape +
    '</clipPath></defs>' +
    landscape(rng('First Light/' + tile.id), forestShape) +
    paintWater(
      tile,
      rivers.map((f) => f.d)
    ) +
    markers(tile, anchors);
  const svg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="384" height="384" viewBox="0 0 100 100">' +
    content +
    '</svg>';
  return { svg, anchors };
}
