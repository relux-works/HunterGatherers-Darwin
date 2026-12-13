import fs from 'node:fs/promises';
import { createServer } from 'node:http';
import { once } from 'node:events';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { indexedPng } from './first-light/indexed-png.mjs';

// The game preview and these offline 432px plates use the same normalized painting instructions.
const mode = process.argv[2];
if (!['--check', '--write'].includes(mode)) throw Error('Use --check or --write');
const root = fileURLToPath(new URL('../../', import.meta.url));
const require = createRequire(path.join(root, 'Portable/package.json'));
const { chromium } = require('playwright');
const pack = path.join(root, 'HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_TUNDRA_DETAIL');
const tiles = JSON.parse(await fs.readFile(path.join(root, 'Specs/tile_db_new.json'))).tiles;
if (tiles.length !== 97 || new Set(tiles.map((t) => t.id)).size !== 97)
  throw Error('Expected 97 distinct northern paintings');
const modules = new Map();
for (const name of ['art.js', 'northern-ink.js'])
  modules.set('/' + name, await fs.readFile(path.join(root, 'Portable/visuals', name)));
const server = createServer((req, res) => {
  if (req.url === '/')
    res
      .writeHead(200, { 'content-type': 'text/html' })
      .end('<!doctype html><meta charset="utf-8">');
  else if (modules.has(req.url))
    res.writeHead(200, { 'content-type': 'text/javascript' }).end(modules.get(req.url));
  else res.writeHead(404).end();
});
const info = { version: 1, author: 'xcode' },
  json = (v) => JSON.stringify(v, null, 2) + '\n';
async function emit(file, b) {
  if (mode === '--check') {
    if (!(await fs.readFile(file)).equals(Buffer.from(b)))
      throw Error('Different northern detail resource: ' + path.relative(root, file));
  } else {
    await fs.mkdir(path.dirname(file), { recursive: true });
    await fs.writeFile(file, b);
  }
}
server.listen(0, '127.0.0.1');
await once(server, 'listening');
let browser;
try {
  browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto('http://127.0.0.1:' + server.address().port);
  let bytes = 0;
  for (const tile of tiles) {
    if (!/^[A-Z0-9_]+$/.test(tile.id)) throw Error('Invalid northern tile ID');
    const data = await page.evaluate(async (definition) => {
      const { fullNorthernPainting } = await import('/art.js');
      const canvas = fullNorthernPainting(definition);
      const pixels = canvas.getContext('2d').getImageData(0, 0, 432, 432).data;
      let encoded = '';
      for (let i = 0; i < pixels.length; i += 0x8000)
        encoded += String.fromCharCode(...pixels.subarray(i, i + 0x8000));
      return btoa(encoded);
    }, tile);
    const file = indexedPng(Buffer.from(data, 'base64'), 432);
    bytes += file.length;
    const folder = path.join(pack, tile.id + '.imageset');
    await emit(
      path.join(folder, 'Contents.json'),
      json({ images: [{ filename: 'tile.png', idiom: 'universal' }], info })
    );
    await emit(path.join(folder, 'tile.png'), file);
  }
  await emit(
    path.join(pack, 'Contents.json'),
    json({ info, properties: { 'provides-namespace': true } })
  );
  console.log(mode, tiles.length + ' tiles', bytes + ' bytes');
} finally {
  await browser?.close();
  server.closeAllConnections();
  await new Promise((r) => server.close(r));
}
