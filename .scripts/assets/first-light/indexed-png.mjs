import { deflateSync } from 'node:zlib';

// Median-cut palette from this painting only. It preserves painted edges at 384px
// without shipping a full RGB image for each tile in the offline installation.
export function indexedPng(input, side) {
  const keys = new Uint16Array(side * side),
    histogram = new Map();
  for (let i = 0; i < keys.length; i++) {
    const red = input[i * 4],
      green = input[i * 4 + 1],
      blue = input[i * 4 + 2];
    const key = ((red >> 3) << 10) | ((green >> 3) << 5) | (blue >> 3);
    keys[i] = key;
    const bin = histogram.get(key) || { key, color: [0, 0, 0], count: 0 };
    bin.color[0] += red;
    bin.color[1] += green;
    bin.color[2] += blue;
    bin.count++;
    histogram.set(key, bin);
  }
  for (const sample of histogram.values()) sample.color = sample.color.map((sum) => sum / sample.count);
  function box(bins) {
    const min = [255, 255, 255],
      max = [0, 0, 0];
    let count = 0;
    for (const entry of bins) {
      count += entry.count;
      entry.color.forEach((v, i) => {
        min[i] = Math.min(min[i], v);
        max[i] = Math.max(max[i], v);
      });
    }
    const ranges = max.map((v, i) => (v - min[i]) * [0.9, 1.1, 0.85][i]);
    const axis = ranges.indexOf(Math.max(...ranges));
    return { bins, count, axis, priority: ranges[axis] * Math.cbrt(count) };
  }
  const boxes = [box([...histogram.values()])];
  while (boxes.length < 128) {
    let target = -1;
    for (let i = 0; i < boxes.length; i++)
      if (boxes[i].bins.length > 1 && (target < 0 || boxes[i].priority > boxes[target].priority))
        target = i;
    if (target < 0) break;
    const b = boxes[target],
      sorted = b.bins.sort((a, c) => a.color[b.axis] - c.color[b.axis] || a.key - c.key);
    let at = 0,
      total = 0;
    while (at < sorted.length - 1 && total < b.count / 2) total += sorted[at++].count;
    boxes.splice(target, 1, box(sorted.slice(0, at)), box(sorted.slice(at)));
  }
  const indices = new Uint8Array(32768),
    palette = [];
  for (const [index, b] of boxes.entries()) {
    for (const v of b.bins) indices[v.key] = index;
    for (let ch = 0; ch < 3; ch++)
      palette.push(Math.round(b.bins.reduce((sum, v) => sum + v.count * v.color[ch], 0) / b.count));
  }
  const compressed = Buffer.alloc((side + 1) * side);
  for (let y = 0; y < side; y++)
    for (let x = 0; x < side; x++) compressed[y * (side + 1) + x + 1] = indices[keys[y * side + x]];
  const header = Buffer.alloc(13);
  header.writeUInt32BE(side, 0);
  header.writeUInt32BE(side, 4);
  header[8] = 8;
  header[9] = 3;
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', header),
    chunk('PLTE', Buffer.from(palette)),
    chunk('IDAT', deflateSync(compressed, { level: 9 })),
    chunk('IEND', Buffer.alloc(0))
  ]);
}
const crcTable = Array.from({ length: 256 }, (_, i) => {
  let a = i;
  for (let j = 0; j < 8; j++) a = a & 1 ? 0xedb88320 ^ (a >>> 1) : a >>> 1;
  return a >>> 0;
});
export function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) crc = crcTable[(crc ^ byte) & 255] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const name = Buffer.from(type),
    out = Buffer.alloc(data.length + 12);
  out.writeUInt32BE(data.length);
  name.copy(out, 4);
  data.copy(out, 8);
  out.writeUInt32BE(crc32(out.subarray(4, -4)), out.length - 4);
  return out;
}
