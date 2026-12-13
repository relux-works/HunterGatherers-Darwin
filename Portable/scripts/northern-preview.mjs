import { inflateSync } from 'node:zlib';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { northernAssets } from './classic-assets.mjs';
import { crc32, indexedPng } from '../../.scripts/assets/first-light/indexed-png.mjs';

const pngSignature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

// Both the plates and the canonical preview use our opaque 8-bit indexed PNG format.
// Compare pixels independently of IDAT compression, but never accept a corrupted container.
function readIndexed(png, side, name) {
  const invalid = () => {
    throw Error('Invalid indexed northern PNG: ' + name);
  };
  if (!png.subarray(0, 8).equals(pngSignature)) invalid();
  let palette,
    ended = false;
  const compressed = [];
  for (let i = 8; i < png.length; ) {
    if (i + 12 > png.length) invalid();
    const length = png.readUInt32BE(i),
      end = i + 8 + length;
    if (end + 4 > png.length || png.readUInt32BE(end) !== crc32(png.subarray(i + 4, end)))
      invalid();
    const type = png.toString('ascii', i + 4, i + 8),
      data = png.subarray(i + 8, end);
    if (i === 8) {
      if (
        type !== 'IHDR' ||
        length !== 13 ||
        data.readUInt32BE(0) !== side ||
        data.readUInt32BE(4) !== side ||
        !data.subarray(8).equals(Buffer.from([8, 3, 0, 0, 0]))
      )
        invalid();
    } else if (
      type === 'PLTE' &&
      !palette &&
      !compressed.length &&
      length >= 3 &&
      length <= 768 &&
      length % 3 === 0
    ) {
      palette = data;
    } else if (type === 'IDAT' && palette) {
      compressed.push(data);
    } else if (type === 'IEND' && length === 0 && compressed.length && end + 4 === png.length) {
      ended = true;
    } else invalid();
    i = end + 4;
  }
  if (!ended) invalid();
  const stride = side + 1;
  const rows = inflateSync(Buffer.concat(compressed), { maxOutputLength: side * stride });
  if (rows.length !== side * stride) invalid();
  for (let y = 0; y < side; y++) {
    if (rows[y * stride] !== 0) invalid();
    for (let i = y * stride + 1; i < (y + 1) * stride; i++)
      if (rows[i] >= palette.length / 3) invalid();
  }
  return { palette, rows };
}

// Regenerate the single preload from the authored plates for verification or an intentional update.
// Every 108px square averages 4 × 4 pixels: the banks remain aligned at the next zoom level.
export function northernPreviewAtlas(files) {
  const tiles = [...files.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  const tileSide = 108,
    columns = 10,
    side = tileSide * columns;
  const pixels = Buffer.alloc(side * side * 4);
  for (const [index, [name, png]] of tiles.entries()) {
    const { palette, rows: source } = readIndexed(png, 432, name);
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

export function assertNorthernPreview(canonical, generated) {
  const actual = readIndexed(canonical, 1080, 'canonical atlas');
  const expected = readIndexed(generated, 1080, 'generated atlas');
  if (actual.palette.equals(expected.palette) && actual.rows.equals(expected.rows)) return;
  for (let y = 0; y < 1080; y++)
    for (let x = 0; x < 1080; x++) {
      const offset = y * 1081 + x + 1;
      if (
        actual.palette.readUIntBE(actual.rows[offset] * 3, 3) !==
        expected.palette.readUIntBE(expected.rows[offset] * 3, 3)
      )
        throw Error(
          'Stale northern preview at (' +
            x +
            ', ' +
            y +
            '). Run node scripts/northern-preview.mjs --write'
        );
    }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const option = process.argv[2];
  if (!['--check', '--write'].includes(option)) throw Error('Use --check or --write');
  const root = fileURLToPath(new URL('../../', import.meta.url));
  const target = path.join(root, 'Portable/northern-preview.png');
  const generated = northernPreviewAtlas(await northernAssets(root));
  try {
    assertNorthernPreview(await fs.readFile(target), generated);
    console.log('The canonical northern preview matches all 97 paintings.');
  } catch (error) {
    if (option === '--check') throw error;
    const scratch = await fs.mkdtemp(path.join(path.dirname(target), '.northern-preview-'));
    try {
      const replacement = path.join(scratch, 'preview.png');
      await fs.writeFile(replacement, generated);
      await fs.rename(replacement, target);
    } finally {
      await fs.rm(scratch, { recursive: true, force: true });
    }
    console.log('Regenerated the canonical northern preview.');
  }
}
