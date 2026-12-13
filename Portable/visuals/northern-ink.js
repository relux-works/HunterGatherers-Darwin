// Original marks for the large northern paintings, in the same greens, lichen and ochre.
const beasts = {
  DEER: [
    'M2 12 6 9 15 9 20 7 22 3 25 4 25 7 29 8 28 10 24 10 21 15 18 16 17 22 15.5 22 15 16 11 15 8.5 18 7 22 5 22 6.5 16 7 14 4 13Z',
    'm22 5-2-4m1.3 2-3-1m6.8 3 2-4m-.5 2 3-1',
    'M8 11q5-2 9-1l-4 2-6 1Z'
  ],
  MAMMOTH: [
    'M1 14 2 8 6 5 11 4 16 3 20 5 23 3 27 5 29 10 28 13 29 16 31 16 30 19 27 20 25 18 24 12 22 11 21 16 20 21 17 22 16 16 11 16 10 22 7 22 6 16 4 15 3 20 1 19 2 14Z',
    '',
    'M3 9q6-6 13-4l-3 2-7 1-2 3Zm14 0 2-2 2 2-1 4Z'
  ],
  AUROCHS: [
    'M2 9 5 6 11 6 16 3 21 4 24 7 27 7 27 11 24 13 21 13 19 17 18 22 16 22 16 15 11 15 7 19 6 22 4 22 5 16 6 14 3 13 2 17 1 17Z',
    '',
    'M5 8 11 7 16 5 15 8 9 10 5 10Z'
  ],
  TIGER: [
    'M6 11C3 11 4 17 1 17Q-1 17-1 14c-2 7 3 8 6 3l2-4 4 .5 2 2-3 5.3 2 1 5.5-6 3.5.5 2.7 4.5 2-.7-1.4-6.1 1.1-2 3.6-.4 2.4-1.9-.3-2.3-2.2-1.1-.7-3-2.8.4-1.8-.7-1.5 2.1-2.7.7-3.1-.5-5.8-.6-4.4.4Z',
    '',
    'm8 7.7 2.4 4.5.4-5.2m2.8 0 2.3 4.5.2-4.3m3.3 0 1.8 4.2.6-4.3m2.1-.3.8 2.7 1.3-2.4m2.8 3.3 1 .2-1.1 1.3Z'
  ]
};

const cream = '#ece0aa';
const digits = {
  2: 'M1 2q2-3 4-.3 1 2-4 5.7h5',
  3: 'M.5 1q5.5-1.5 4.1 2Q4 4 2 4.2q5.4-.7 3.2 2.8Q3.5 9 .5 7.6',
  4: 'M5 8V0L.2 5.5h6.4'
};
const fill = (c, d, color) => {
  c.fillStyle = color;
  c.fill(new Path2D(d));
};
const stroke = (c, d, color, w) => {
  c.strokeStyle = color;
  c.lineWidth = w;
  c.stroke(new Path2D(d));
};

export function drawMark(c, mark, assets, count) {
  if (beasts[mark]) {
    const [body, lines, pattern] = beasts[mark];
    c.save();
    const side = count > 1 ? 0.47 : 0.54;
    c.scale(side, side);
    c.translate(-15, -12);
    c.lineJoin = 'round';
    c.lineCap = 'round';
    stroke(c, body, cream, 2.1);
    fill(c, body, mark === 'TIGER' ? '#998256' : '#50503a');
    fill(c, pattern, mark === 'TIGER' ? '#404536' : '#8c8a61');
    if (lines) stroke(c, lines, '#474e37', 1.55);
    if (mark === 'MAMMOTH') fill(c, 'M22 11q6 7 9-.5-.1 8-7 6Z', cream);
    if (mark === 'AUROCHS')
      fill(c, 'M22 8q6.7 1 8.4-6.7 1.2 8.5-5.6 9.5M23.7 7q-4.2 0-5.7-5.3 0 6 4.6 7.7Z', cream);
    c.restore();
    return true;
  }
  if (mark === 'fish') {
    c.save();
    c.scale(0.65, 0.65);
    const fish = 'M-11-3.8-6-.9Q-1-6 4-2l3 2-3.8 2Q-1 5-6 .9l-5 3 1.1-4Z';
    stroke(c, fish, cream, 1.8);
    fill(c, fish, '#365c59');
    fill(c, 'M-5-1Q.1-3.5 2.8-1.9L-3.6.1Z', '#8cb2a0');
    if (assets.fish > 1) {
      c.translate(10, -4);
      c.fillStyle = '#426b60';
      c.beginPath();
      if (c.roundRect) c.roundRect(-1.6, -1.7, 9.3, 11.4, 2.1);
      else {
        c.moveTo(0.5, -1.7);
        c.lineTo(5.6, -1.7);
        c.quadraticCurveTo(7.7, -1.7, 7.7, 0.4);
        c.lineTo(7.7, 7.6);
        c.quadraticCurveTo(7.7, 9.7, 5.6, 9.7);
        c.lineTo(0.5, 9.7);
        c.quadraticCurveTo(-1.6, 9.7, -1.6, 7.6);
        c.lineTo(-1.6, 0.4);
        c.quadraticCurveTo(-1.6, -1.7, 0.5, -1.7);
      }
      c.fill();
      stroke(c, digits[assets.fish], cream, 1.4);
    }
    c.restore();
    return true;
  }
  return false;
}

const mix = (p, q, t) => p.map((a, i) => a + (q[i] - a) * t);
const unit = (x, y) => {
  const a = Math.hypot(x, y) || 1;
  return [x / a, y / a];
};
const along = (p, u, d) => p.map((a, i) => a + u[i] * d);
const perpendicular = (p) => [-p[1], p[0]];
const toward = (a, b) => unit(b[0] - a[0], b[1] - a[1]);
const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
const port = { N: [50, 0], E: [100, 50], S: [50, 100], W: [0, 50] };
const inward = { N: [0, 1], E: [-1, 0], S: [0, -1], W: [1, 0] };

function stream(sideA, sideB, anchor, lake, meander) {
  const first = port[sideA];
  const last = sideB ? port[sideB] : lake ? [50, 50] : anchor;
  const knots = [first];
  function reach(a, b, offset) {
    const length = dist(a, b);
    if (length > 17)
      knots.push(
        along(mix(a, b, 0.49), perpendicular(toward(a, b)), offset * Math.min(length / 32, 1))
      );
    if (length > 0.1) knots.push(b);
  }
  reach(first, anchor, meander);
  reach(anchor, last, -meander * 0.77);
  if (knots.length < 2) return null;
  const tangents = knots.map((p, i) =>
    i === 0
      ? inward[sideA]
      : i === knots.length - 1
        ? sideB
          ? inward[sideB].map((d) => -d)
          : toward(knots[i - 1], p)
        : toward(knots[i - 1], knots[i + 1])
  );
  const path = new Path2D();
  path.moveTo(...first);
  const samples = [];
  for (let i = 1; i < knots.length; i++) {
    const a = knots[i - 1],
      b = knots[i],
      len = dist(a, b) / 3;
    const c = along(a, tangents[i - 1], len),
      d = along(b, tangents[i], -len);
    path.bezierCurveTo(...c, ...d, ...b);
    for (let k = 1; k <= 10; k++) {
      const t = k / 10,
        a1 = mix(a, c, t),
        b1 = mix(c, d, t),
        c1 = mix(d, b, t);
      samples.push(mix(mix(a1, b1, t), mix(b1, c1, t), t));
    }
  }
  return { path, samples };
}

export function paintWater(c, tile, centers, random) {
  const water = [];
  for (const [i, f] of tile.connections.entries()) {
    if (f.type !== 'RIVER_SEGMENT') continue;
    const ends = f.connects.filter((s) => s !== 'CENTER').map((s) => s[0]);
    if (!ends.length) continue;
    const anchor = centers[i].map((q) => q * 100);
    const main = stream(ends[0], ends[1], anchor, Boolean(tile.has_lake), 1.2 + random() * 3.4);
    if (main) water.push(main);
    for (const tail of ends.slice(2)) {
      const branch = stream(tail, null, anchor, false, 1);
      if (branch) water.push(branch);
    }
  }
  for (const [color, width] of [
    ['#697952', 10.7],
    ['#adc39a', 9.5],
    ['#4d786a', 8.5],
    ['#7cafa0', 6.9]
  ]) {
    c.strokeStyle = color;
    c.lineWidth = width;
    for (const arm of water) c.stroke(arm.path);
  }
  for (const { samples } of water) {
    for (const [j, t] of [0.18, 0.43, 0.7, 0.85].entries()) {
      const at = Math.min(samples.length - 2, Math.max(1, Math.floor(t * samples.length)));
      const u = toward(samples[at - 1], samples[at + 1]),
        normal = perpendicular(u);
      const p = along(samples[at], normal, (j % 2 ? 1 : -1) * 1.8),
        q = along(p, u, 2.8);
      c.beginPath();
      c.moveTo(...p);
      c.quadraticCurveTo(...along(mix(p, q, 0.5), normal, 0.55), ...q);
      c.strokeStyle = j % 3 ? '#b8d2b3' : '#649589';
      c.lineWidth = 0.68;
      c.stroke();
    }
  }
  if (tile.has_lake) {
    fill(c, 'M37 49q2-8 12-9 11-2 14 5 4 9-7 13-14 6-20-2-2-4 1-7Z', '#618f82');
    stroke(c, 'M38.8 48.5q2-7 11-7.5m9.3 13q-4.4 4.5-10.4 4.2m-7.4-4.1 3-.8', '#a5c5a6', 1);
  }
}

export function star(c) {
  fill(c, 'M88 6q.4 4.8 5.3 6-4.9 1.1-5.3 6-.9-4.9-5.3-6 4.6-.9 5.3-6Z', '#f4e3aa');
}
