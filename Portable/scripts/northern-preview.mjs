import { inflateSync } from 'node:zlib';
import { indexedPng } from '../../.scripts/assets/first-light/indexed-png.mjs';

// The single preload is derived from the exact authored plates during packaging.
// Every 108px square averages 4 × 4 pixels: the banks remain aligned at the next zoom level.
export function northernPreviewAtlas(files) {
  const tiles = [...files.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  const tileSide = 108,
    columns = 10,
    side = tileSide * columns;
  const pixels = Buffer.alloc(side * side * 4);
  for (const [index, [name, png]] of tiles.entries()) {
    if (
      png.readUInt32BE(16) !== 432 ||
      png.readUInt32BE(20) !== 432 ||
      png[24] !== 8 ||
      png[25] !== 3
    )
      throw Error('Expected a 432px indexed northern plate: ' + name);
    let palette;
    const parts = [];
    for (let i = 8; i < png.length; ) {
      const size = png.readUInt32BE(i),
        type = png.toString('ascii', i + 4, i + 8),
        data = png.subarray(i + 8, i + 8 + size);
      if (type === 'PLTE') palette = data;
      if (type === 'IDAT') parts.push(data);
      i += size + 12;
    }
    const source = inflateSync(Buffer.concat(parts), { maxOutputLength: 432 * 433 });
    if (!palette || source.length !== 432 * 433) throw Error('Incomplete northern plate: ' + name);
    for (let y = 0; y < 432; y++)
      if (source[y * 433] !== 0) throw Error('Expected the northern encoder row filter: ' + name);
    const left = (index % columns) * tileSide,
      top = Math.floor(index / columns) * tileSide;
    for (let y = 0; y < tileSide; y++)
      for (let x = 0; x < tileSide; x++) {
        const target = ((top + y) * side + left + x) * 4;
        let red = 0,
          green = 0,
          blue = 0;
        for (let j = 0; j < 4; j++)
          for (let k = 0; k < 4; k++) {
            const color = source[(y * 4 + j) * 433 + 1 + x * 4 + k] * 3;
            red += palette[color];
            green += palette[color + 1];
            blue += palette[color + 2];
          }
        pixels[target] = Math.round(red / 16);
        pixels[target + 1] = Math.round(green / 16);
        pixels[target + 2] = Math.round(blue / 16);
        pixels[target + 3] = 255;
      }
  }
  return indexedPng(pixels, side);
}
