import { createRequire } from 'node:module';
import path from 'node:path';
import fs from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { paint, terrainMask } from './paint.mjs';
import { indexedPng } from './indexed-png.mjs';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const require = createRequire(path.join(root, 'Portable/package.json'));
const { chromium } = require('playwright');
const [command, location] = process.argv.slice(2);
if (!['--write', '--check', '--sample'].includes(command) || (command === '--sample' && !location))
  throw Error('Use --sample OUTPUT, --check or --write');
const native = path.join(root, 'HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_DAWN');
const info = { version: 1, author: 'xcode' };
const json = (value) => JSON.stringify(value, null, 2) + '\n';
const tiles = JSON.parse(await fs.readFile(path.join(root, 'Specs/tile_db.json'))).tiles;
if (tiles.length !== 95 || new Set(tiles.map((t) => t.id)).size !== 95)
  throw Error('Expected the 95 distinct Ancient Trails IDs');
const examples = [
  'START_01',
  'REG_RIVER_STRAIGHT_01',
  'REG_RIVER_CURVE_01',
  'REG_LAKE_3WAY_01',
  'REG_FOREST_CAP_01',
  'REG_FOREST_BRIDGE_01',
  'REG_FOREST_SPLIT_01',
  'REG_FOREST_CORNER_01',
  'MEN_DOUBLE_MAMMOTH',
  'MEN_RIVER_CROSSING',
  'MEN_FOREST_CATHEDRAL',
  'MEN_LAKE_FISH_BONUS',
  'MEN_SHAMAN',
  'MEN_WILDFIRE',
  'MEN_RAFT'
];
async function file(filename, bytes) {
  if (command === '--check') {
    if (!(await fs.readFile(filename)).equals(Buffer.from(bytes)))
      throw Error('Different First Light resource: ' + path.relative(root, filename));
  } else {
    await fs.mkdir(path.dirname(filename), { recursive: true });
    await fs.writeFile(filename, bytes);
  }
}
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 920, height: 920 }, deviceScaleFactor: 1 });
  const sample = command === '--sample';
  const chosen = sample ? examples.map((id) => tiles.find((t) => t.id === id)) : tiles;
  const thumbnails = [],
    anchors = { version: 1, tiles: {} };
  let size = 0;
  for (const tile of chosen) {
    if (!/^[A-Z0-9_]+$/.test(tile.id)) throw Error('Invalid original tile ID');
    const mask = await page.evaluate(async (svg) => {
      const image = new Image(),
        url = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
      try {
        image.src = url;
        await image.decode();
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 100;
        const ctx = canvas.getContext('2d', { willReadFrequently: true });
        ctx.drawImage(image, 0, 0);
        const data = ctx.getImageData(0, 0, 100, 100).data;
        return Array.from({ length: 10000 }, (_, i) => Math.round(data[4 * i] / 20));
      } finally {
        URL.revokeObjectURL(url);
      }
    }, terrainMask(tile));
    const art = paint(tile, mask);
    anchors.tiles[tile.id] = art.anchors;
    const base = await page.evaluate(async (svg) => {
      const img = new Image();
      const url = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
      try {
        img.src = url;
        await img.decode();
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 384;
        const ctx = canvas.getContext('2d', { willReadFrequently: true });
        ctx.drawImage(img, 0, 0);
        const data = ctx.getImageData(0, 0, 384, 384).data;
        let binary = '';
        for (let i = 0; i < data.length; i += 0x8000)
          binary += String.fromCharCode(...data.subarray(i, i + 0x8000));
        return btoa(binary);
      } finally {
        URL.revokeObjectURL(url);
      }
    }, art.svg);
    const png = indexedPng(Buffer.from(base, 'base64'), 384);
    size += png.length;
    if (sample) {
      thumbnails.push({ id: tile.id, src: 'data:image/png;base64,' + png.toString('base64') });
      await file(path.join(location, tile.id + '.png'), png);
    } else {
      const dir = path.join(native, tile.id + '.imageset');
      await file(
        path.join(dir, 'Contents.json'),
        json({ images: [{ filename: 'tile.png', idiom: 'universal' }], info })
      );
      await file(path.join(dir, 'tile.png'), png);
    }
  }
  if (sample) {
    const cards = thumbnails
      .map(
        ({ id, src }) =>
          '<figure><img src="' +
          src +
          '"><figcaption>' +
          id
            .replace(/^(REG_|MEN_)/, '')
            .replace(/_0\d$/, '')
            .replaceAll('_', ' ') +
          '</figcaption></figure>'
      )
      .join('');
    await page.setContent(
      '<style>*{box-sizing:border-box}body{margin:0;padding:24px;background:#1a2a27;color:#f1d59d;font:13px system-ui}h1{font:32px Georgia;margin:0 0 15px}main{display:grid;grid-template-columns:repeat(5,1fr);gap:10px}figure{margin:0}img{width:100%;display:block}figcaption{font-size:10px;letter-spacing:1px;padding:4px 0}</style><h1>First Light · Ancient Trails</h1><main>' +
        cards +
        '</main>'
    );
    await page.locator('body').screenshot({ path: path.join(location, 'contact.png') });
  } else {
    await file(
      path.join(native, 'Contents.json'),
      json({ info, properties: { 'provides-namespace': true } })
    );
    await file(path.join(root, 'Specs/first_light_anchors.json'), json(anchors));
  }
  console.log(command, chosen.length + ' tiles', size + ' bytes');
} finally {
  await browser.close();
}
