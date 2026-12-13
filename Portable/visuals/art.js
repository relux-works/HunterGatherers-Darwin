import * as northernInk from './northern-ink.js';
// Original map marks. Coordinates are normalized to the unrotated tile definition.
export const colors = ['#e9b65d', '#ed856e', '#8fc399', '#86c4dc', '#c7a2db'];
const paths = {
  camp: 'M2 20 12 3l10 17H2Zm6 0 4-7 4 7m-6-13 4 0',
  book: 'M3 5q5-1 9 2 4-3 9-2v14q-5-1-9 2-4-3-9-2V5Zm9 2v14',
  settings:
    'M9 4l1-2h4l1 2 3 2 2 .3 2 3.4-1.3 1.8v3l1.2 1.8-2 3.3-2-.1-3 1.4-1 2h-4l-1-2-3-1.5-2 .1-2-3.3 1.2-1.8v-3L2 9.7l2-3.4L6 6 9 4ZM15.5 12.5a3.5 3.5 0 1 1-7 0 3.5 3.5 0 0 1 7 0Z',
  play: 'm7 4 13 8-13 8V4Z',
  people:
    'M16 20v-2a5 5 0 0 0-5-5H9a5 5 0 0 0-5 5v2m11-9a4 4 0 0 0 0-8m3 11q4 1 4 6M13 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z',
  tiles: 'm2 8 7-5 7 5-7 5-7-5Zm7 5v7m-7-8 7 5 7-5m1-8 5 4-5 4',
  layers: 'm2 7 10-5 10 5-10 5L2 7Zm0 5 10 5 10-5M2 17l10 5 10-5',
  close: 'm6 6 12 12M18 6 6 18',
  arrow: 'M3 12h17m-7-7 7 7-7 7',
  back: 'M21 12H4m7-7-7 7 7 7',
  plus: 'M4 12h16M12 4v16',
  minus: 'M4 12h16',
  fit: 'M8 3H3v5m13-5h5v5M3 16v5h5m8 0h5v-5M9 12h6m-3-3v6',
  rotate: 'M19 11a7 7 0 1 1-4-6m0-4v5h5',
  flag: 'M5 22V3q4-3 8 0 3 2 7 0v11q-5 2-8-1-4-2-7 1',
  network:
    'M9 12a3 3 0 1 0-6 0 3 3 0 0 0 6 0Zm12-7a3 3 0 1 0-6 0 3 3 0 0 0 6 0Zm0 14a3 3 0 1 0-6 0 3 3 0 0 0 6 0ZM9 11l6-4m-6 6 6 4',
  copy: 'M8 8h13v13H8V8ZM3 15V3h12',
  menu: 'M3 6h18M3 12h18M3 18h18',
  sun: 'M12 1v3m0 16v3M1 12h3m16 0h3m-3.5-7.5-2 2m-11 11-2 2m15 0-2-2m-11-11-2-2M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0Z'
};
export function icon(name) {
  return (
    '<span class="icon" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="' +
    (paths[name] || '') +
    '"/></svg></span>'
  );
}
export function fillIcons(root = document) {
  root.querySelectorAll('[data-icon]').forEach((el) => {
    el.innerHTML = icon(el.dataset.icon).replace(/^<span[^>]*>|<\/span>$/g, '');
    el.setAttribute('aria-hidden', 'true');
  });
}
function hash(s) {
  let a = 2166136261;
  for (const c of s) a = Math.imul(a ^ c.charCodeAt(0), 16777619);
  return a >>> 0;
}
function random(a) {
  return () => {
    a = (Math.imul(a, 1664525) + 1013904223) >>> 0;
    return a / 4294967296;
  };
}
function poly(c, points, fill) {
  c.beginPath();
  points.forEach(([x, y], i) => (i ? c.lineTo(x, y) : c.moveTo(x, y)));
  c.closePath();
  c.fillStyle = fill;
  c.fill();
}
function line(c, points, color, width) {
  c.strokeStyle = color;
  c.lineWidth = width;
  c.beginPath();
  points.forEach(([x, y], i) => (i ? c.lineTo(x, y) : c.moveTo(x, y)));
  c.stroke();
}
function tree(c, x, y, s, ink, light) {
  poly(
    c,
    [
      [x, y - s],
      [x + s * 0.21, y - s * 0.48],
      [x + s * 0.11, y - s * 0.5],
      [x + s * 0.34, y - s * 0.19],
      [x + s * 0.16, y - s * 0.21],
      [x + s * 0.38, y],
      [x - s * 0.38, y],
      [x - s * 0.16, y - s * 0.21],
      [x - s * 0.31, y - s * 0.18],
      [x - s * 0.12, y - s * 0.5],
      [x - s * 0.2, y - s * 0.47]
    ],
    ink
  );
  if (light)
    line(
      c,
      [
        [x, y - s * 0.76],
        [x - s * 0.1, y - s * 0.49],
        [x, y - s * 0.5],
        [x - s * 0.19, y - s * 0.21]
      ],
      light,
      s * 0.042
    );
}
function ridge(c, r, y, amplitude, color) {
  const pts = [
    [0, 116],
    [0, y]
  ];
  let a = y;
  for (let x = 0; x <= 152; x += 3) {
    a += (r() - 0.47) * amplitude;
    a += (y - a) * 0.1;
    pts.push([x, a]);
  }
  pts.push([152, 116]);
  poly(c, pts, color);
}
export function paintPack(canvas, scene) {
  const c = canvas.getContext('2d');
  const r = random(hash(scene));
  c.save();
  c.scale(canvas.width / 150, canvas.height / 118);
  const camp = scene === 'camp';
  c.fillStyle = camp ? '#b3a078' : '#a7c7b2';
  c.fillRect(0, 0, 150, 118);
  c.fillStyle = camp ? '#f4cb82' : '#d7cfa3';
  c.beginPath();
  c.arc(camp ? 106 : 44, 23, 11, 0, 7);
  c.fill();
  ridge(c, r, 37, 8, camp ? '#82765a' : '#779d91');
  ridge(c, r, 57, 9, camp ? '#596b56' : '#557c70');
  ridge(c, r, 69, 5, '#3e5b4c');
  for (let i = 0; i < 32; i++) {
    const x = r() * 150,
      y = 58 + r() * 24;
    tree(c, x, y, 6 + r() * 11, '#385645');
  }
  poly(
    c,
    [
      [0, 90],
      [36, 74],
      [90, 69],
      [150, 80],
      [150, 118],
      [0, 118]
    ],
    camp ? '#b69864' : '#8d9f72'
  );
  if (camp) {
    for (const [x, y, s] of [
      [48, 86, 16],
      [91, 83, 21],
      [70, 94, 34]
    ]) {
      poly(
        c,
        [
          [x - s * 0.6, y],
          [x, y - s],
          [x + s * 0.6, y]
        ],
        '#d8b27b'
      );
      poly(
        c,
        [
          [x, y - s],
          [x + s * 0.6, y],
          [x + s * 0.15, y]
        ],
        '#9e6843'
      );
      poly(
        c,
        [
          [x - s * 0.16, y],
          [x, y - s * 0.43],
          [x + s * 0.15, y]
        ],
        '#493c2d'
      );
      line(
        c,
        [
          [x - s * 0.12, y - s * 1.1],
          [x + s * 0.5, y]
        ],
        '#765437',
        1
      );
    }
    poly(
      c,
      [
        [79, 101],
        [82, 90],
        [83, 97],
        [86, 92],
        [87, 101]
      ],
      '#fbc264'
    );
  } else {
    poly(
      c,
      [
        [120, 68],
        [115, 73],
        [137, 84],
        [107, 94],
        [60, 101],
        [31, 118],
        [0, 118],
        [43, 96],
        [119, 82],
        [104, 73],
        [111, 68]
      ],
      '#86c2ac'
    );
    for (let i = 0; i < 14; i++) {
      const x = r() * 78,
        y = 74 + r() * 25;
      tree(c, x, y, 8 + r() * 15, '#2d5042', '#87a380');
    }
  }
  for (let i = 0; i < 235; i++) {
    const x = r() * 150,
      y = 80 + r() * 38;
    line(
      c,
      [
        [x, y],
        [x + 2 + r() * 3, y - 1]
      ],
      r() > 0.5 ? '#f3d9a14d' : '#344e3a42',
      0.65
    );
  }
  for (let i = 0; i < 3; i++) {
    const x = r() * 110 + 15,
      y = r() * 12 + 12;
    line(
      c,
      [
        [x - 3, y],
        [x, y + 1.6],
        [x + 3, y - 1]
      ],
      '#5a674f',
      0.7
    );
  }
  c.restore();
}

const edgeMid = { N: [0.5, 0], E: [1, 0.5], S: [0.5, 1], W: [0, 0.5] };
const slot = (name) => {
  const [side, position] = name.split('_');
  const t = position === 'LEFT' ? 0.16 : position === 'RIGHT' ? 0.84 : 0.5;
  if (side === 'N') return [t, 0];
  if (side === 'E') return [1, t];
  if (side === 'S') return [1 - t, 1];
  if (side === 'W') return [0, 1 - t];
  return [0.5, 0.5];
};
function anchors(tile) {
  return tile.connections.map((c) => {
    const a = tile.visual_anchors?.features?.find((a) => a.connection_id === c.id);
    if (a) return [a.x, a.y];
    if (c.type === 'LAKE') return [0.5, 0.5];
    const links = c.connects.map(slot);
    return links.length
      ? links.reduce(([x, y], [a, b]) => [x + a / links.length, y + b / links.length], [0, 0])
      : [0.5, 0.5];
  });
}
const animalPaths = {
  MAMMOTH:
    'M0 5Q-4 0-1-4Q1-8 7-7Q13-7 15-2L17-2 18 2Q18 7 20 5Q20 9 17 8L15 3 14 3 14 8 11 8 11 3 6 4 5 8 2 8 2 4Z',
  AUROCHS: 'M-2 1Q-1-5 7-4L12-5 15-3 18-6 17-2 19-1 17 2 13 2 12 6 10 6 10 2 4 3 3 7 1 7 1 2Z',
  DEER: 'M0 1Q1-3 8-2L12-1 14-6 15-8 16-6 18-5 16-3 14 1 11 4 12 8 10 8 8 4 4 4 2 8 0 8 1 3Z M15-7 14-12 15-10 17-13 16-9 19-10 16-7Z',
  TIGER:
    'M0 2Q0-3 6-3L11-2 14-4 17-4 18-3 18 0 14 1 12 3 12 7 10 7 9 3 4 3 2 7 0 7 1 2Q-4 1-4-3Q-7-7-3-6Q-2-4-2-2Z',
  fish: 'M-5 0Q0-6 6 0Q0 6-5 0Zm0 0-4 4v-8Z',
  menhir: 'M-4 6-3-6 0-9 4-5 5 6Z',
  mushrooms: 'M-6 0Q-5-8 0-8Q4-8 6 0H2L3 6H-2L-1 0Z'
};
const spritePaths = new Map(Object.entries(animalPaths).map(([k, v]) => [k, new Path2D(v)]));
const artCache = new Map();
const terrains = { forest: [98, 127, 82], grass: [183, 180, 120] };
function terrainAt(x, y, sites) {
  let near = Infinity;
  let kind = 'grass';
  for (const s of sites) {
    const d = (x - s.x) ** 2 + (y - s.y) ** 2;
    if (d < near) {
      near = d;
      kind = s.kind;
    }
  }
  return kind;
}
const previewBudget = 2 * 1024 * 1024;
let previewPixels = 0;
function thumbnail(tile, pixelSize, detailed) {
  const size = pixelSize <= 60 ? 48 : pixelSize <= 100 ? 96 : 144;
  const prefix = (detailed ? 'north/' : 'archive/') + tile.id + '/';
  for (const available of [48, 96, 144]) {
    if (available < size) continue;
    const key = prefix + available;
    const cached = artCache.get(key);
    if (cached) {
      artCache.delete(key);
      artCache.set(key, cached);
      return cached;
    }
  }
  const surface = renderNorthern(tile, size, detailed ? northernInk : undefined);
  artCache.set(prefix + size, surface);
  previewPixels += size * size;
  while (previewPixels > previewBudget) {
    const [key, oldest] = artCache.entries().next().value;
    artCache.delete(key);
    previewPixels -= oldest.width * oldest.height;
  }
  return surface;
}
export function tileArtwork(tile, pixelSize = 144) {
  return thumbnail(tile, pixelSize, false);
}
export function northernPreview(tile, pixelSize = 144) {
  return thumbnail(tile, pixelSize, true);
}
export function fullNorthernPainting(tile) {
  return renderNorthern(tile, 432, northernInk);
}

// Exported for offline image authoring. Game frames use the bounded density tiers above.
function renderNorthern(tile, n, detail) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = n;
  const c = canvas.getContext('2d');
  const r = random(hash(tile.id));
  const centers = anchors(tile);
  const sites = [];
  tile.connections.forEach((v, i) => {
    if (!['FOREST', 'GRASSLAND'].includes(v.type)) return;
    const kind = v.type === 'FOREST' ? 'forest' : 'grass';
    const [x, y] = centers[i];
    sites.push({ x, y, kind });
    for (const k of v.connects) {
      const [x, y] = slot(k);
      sites.push({ x, y, kind });
    }
  });
  const grainRandom = random(hash(tile.id + '/grain'));
  const grainSide = 72;
  const grainGrid = detail
    ? Float32Array.from({ length: grainSide * grainSide }, () => grainRandom() - 0.5)
    : null;
  const pixels = c.createImageData(n, n);
  for (let y = 0; y < n; y++)
    for (let x = 0; x < n; x++) {
      const kind = terrainAt(
        x / n + 0.013 * Math.sin((y / n) * 21.6),
        y / n + 0.013 * Math.cos((x / n) * 24.48),
        sites
      );
      const base = terrains[kind];
      let fiber;
      if (grainGrid) {
        const fx = (x / n) * (grainSide - 1),
          fy = (y / n) * (grainSide - 1),
          gx = Math.floor(fx),
          gy = Math.floor(fy);
        const dx = fx - gx,
          dy = fy - gy,
          index = gy * grainSide + gx;
        fiber =
          (grainGrid[index] * (1 - dx) + grainGrid[index + 1] * dx) * (1 - dy) +
          (grainGrid[index + grainSide] * (1 - dx) + grainGrid[index + grainSide + 1] * dx) * dy;
      } else fiber = grainRandom() - 0.5;
      const grain = fiber * 8 + 3 * Math.sin((x * 10.8 + y * 7.2) / n);
      const k = (y * n + x) * 4;
      pixels.data[k] = base[0] + grain;
      pixels.data[k + 1] = base[1] + grain;
      pixels.data[k + 2] = base[2] + grain;
      pixels.data[k + 3] = 255;
    }
  c.putImageData(pixels, 0, 0);
  c.save();
  c.scale(n / 100, n / 100);
  c.lineCap = 'round';
  for (let j = 0; j < 99; j++) {
    const x = r() * 100,
      y = r() * 100;
    if (terrainAt(x / 100, y / 100, sites) === 'forest')
      tree(c, x, y, 4 + r() * 8, r() > 0.5 ? '#496e50' : '#58794f', '#a5ac6f');
    else
      line(
        c,
        [
          [x - 1, y],
          [x + 2, y - 2],
          [x + 2.5, y - 3]
        ],
        '#898f596e',
        0.7
      );
  }
  if (detail) detail.paintWater(c, tile, centers, random(hash(tile.id + '/water')));
  else {
    for (const [i, v] of tile.connections.entries()) {
      if (v.type !== 'RIVER_SEGMENT') continue;
      const [ax, ay] = centers[i].map((q) => q * 100);
      const links = v.connects
        .filter((s) => s !== 'CENTER')
        .map((s) => edgeMid[s[0]])
        .filter(Boolean);
      if (!links.length) continue;
      c.beginPath();
      const [px, py] = links[0].map((q) => q * 100);
      c.moveTo(px, py);
      c.quadraticCurveTo(px * 0.6 + ax * 0.4, py * 0.6 + ay * 0.4, ax, ay);
      if (links.length > 1) {
        const [qx, qy] = links[1].map((q) => q * 100);
        c.quadraticCurveTo(ax * 0.4 + qx * 0.6, ay * 0.4 + qy * 0.6, qx, qy);
      } else if (tile.has_lake) c.lineTo(50, 50);
      c.strokeStyle = '#496d60';
      c.lineWidth = 10;
      c.stroke();
      c.strokeStyle = '#80b5a3';
      c.lineWidth = 7;
      c.stroke();
      c.strokeStyle = '#b8d5b8';
      c.lineWidth = 1;
      c.stroke();
      for (const p of links.slice(2)) {
        line(
          c,
          [
            [ax, ay],
            [p[0] * 100, p[1] * 100]
          ],
          '#80b5a3',
          7
        );
      }
    }
    if (tile.has_lake) {
      c.fillStyle = '#618f82';
      c.beginPath();
      c.ellipse(50, 50, 13, 10, -0.3, 0, 7);
      c.fill();
      c.strokeStyle = '#a1c5ab';
      c.lineWidth = 1.4;
      c.stroke();
    }
  }
  tile.connections.forEach((v, i) => {
    const a = v.assets || {};
    const marks = [
      ...(a.animals || []),
      ...(a.menhir ? ['menhir'] : []),
      ...(a.mushrooms ? ['mushrooms'] : []),
      ...(a.fish ? ['fish'] : [])
    ];
    marks.forEach((mark, j) => {
      const p = spritePaths.get(mark);
      if (!p) return;
      const [x, y] = centers[i];
      c.save();
      c.translate(
        Math.max(8, Math.min(89, x * 100 + (j - (marks.length - 1) / 2) * 11)),
        Math.max(10, Math.min(89, y * 100 + 2))
      );
      if (detail && detail.drawMark(c, mark, a, marks.length)) {
        c.restore();
        return;
      }
      c.scale(mark === 'fish' ? 0.64 : 0.63, mark === 'fish' ? 0.64 : 0.63);
      if (a.animals?.includes(mark)) c.translate(-7, 1);
      c.strokeStyle = '#eee1a9';
      c.lineWidth = 2.2;
      c.stroke(p);
      c.fillStyle = mark === 'fish' ? '#345e60' : mark === 'menhir' ? '#565b50' : '#514c36';
      c.fill(p);
      if (mark === 'fish' && a.fish > 1) {
        c.font = 'bold 11px sans-serif';
        c.fillText(String(a.fish), 7, 3);
      }
      c.restore();
    });
  });
  if (tile.special && tile.special !== 'NONE') {
    c.fillStyle = '#794c31';
    poly(
      c,
      [
        [88, 2],
        [98, 12],
        [88, 22],
        [78, 12]
      ],
      '#805538'
    );
    if (detail) detail.star(c);
    else {
      c.fillStyle = '#f7e3ac';
      c.font = 'bold 12px serif';
      c.textAlign = 'center';
      c.fillText('✦', 88, 16);
    }
  }
  c.strokeStyle = '#4b4d3299';
  c.lineWidth = 1;
  c.strokeRect(0.5, 0.5, 99, 99);
  c.restore();
  return canvas;
}
export function drawRotated(c, image, x, y, size, rotation = 0) {
  c.save();
  c.translate(x + size / 2, y + size / 2);
  c.rotate((rotation * Math.PI) / 2);
  if (image.source)
    c.drawImage(
      image.source,
      image.left,
      image.top,
      image.side,
      image.side,
      -size / 2,
      -size / 2,
      size,
      size
    );
  else c.drawImage(image, -size / 2, -size / 2, size, size);
  c.restore();
}
export function rotatedAnchor(anchor, rotation = 0) {
  let { x, y } = anchor || { x: 0.5, y: 0.5 };
  for (let i = 0; i < rotation; i++) [x, y] = [1 - y, x];
  return { x, y };
}
