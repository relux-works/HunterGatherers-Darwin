// Generate small unrotated clue envelopes from the existing northern, original and First Light artwork.
import fs from 'node:fs/promises';
import { createServer } from 'node:http';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { paint, terrainMask } from '../assets/first-light/paint.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const require = createRequire(path.join(root, 'Portable/package.json'));
const { chromium } = require('playwright');
const output = path.join(root, 'HunterGatherers-iOS/App/Assets/painted-clues.json');
const catalog = path.join(root, 'HunterGatherers-iOS/App/Assets/Assets.xcassets');
const args = process.argv.slice(2);
if (args.length > 1 || (args.length && args[0] !== '--check')) throw Error('Expected [--check]');
const load = async (name) => JSON.parse(await fs.readFile(path.join(root, 'Specs', name)));
const modern = (await load('tile_db_new.json')).tiles,
  ancient = (await load('tile_db.json')).tiles;
const canonicalDawn = (await load('first_light_anchors.json')).tiles;
const modules = new Map(
  await Promise.all(
    ['art.js', 'northern-ink.js'].map(async (name) => [
      '/' + name,
      await fs.readFile(path.join(root, 'Portable/visuals', name))
    ])
  )
);
const server = createServer((req, res) => {
  if (modules.has(req.url)) {
    res.setHeader('content-type', 'text/javascript');
    res.end(modules.get(req.url));
  } else {
    res.setHeader('content-type', 'text/html');
    res.end('<!doctype html><meta charset="utf-8">');
  }
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
let browser;
try {
  browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto('http://127.0.0.1:' + server.address().port);
  const families = { north: {}, ink: {}, scout: {}, dawn: {} };

  // Pixel changes between two otherwise identical northern paintings contain only the symbols.
  // Trace connected components so separate clues in the same feature do not block empty terrain.
  const north = await page.evaluate(async (tiles) => {
    const { fullNorthernPainting } = await import('./art.js');
    return tiles.map((tile) => {
      const blank = {
        ...tile,
        special: 'NONE',
        connections: tile.connections.map((c) => ({
          ...c,
          assets: { animals: [], fish: 0, mushrooms: 0, menhir: false }
        }))
      };
      const read = (t) => fullNorthernPainting(t).getContext('2d').getImageData(0, 0, 432, 432).data;
      const a = read(tile),
        b = read(blank),
        side = 432,
        different = new Uint8Array(side * side);
      for (let i = 0; i < different.length; i++) {
        const k = i * 4;
        different[i] =
          Math.max(Math.abs(a[k] - b[k]), Math.abs(a[k + 1] - b[k + 1]), Math.abs(a[k + 2] - b[k + 2])) > 8;
      }
      const boxes = [],
        stack = [];
      for (let start = 0; start < different.length; start++) {
        if (!different[start]) continue;
        let left = side,
          top = side,
          right = 0,
          bottom = 0,
          count = 0;
        different[start] = 0;
        stack.push(start);
        while (stack.length) {
          const i = stack.pop(),
            x = i % side,
            y = Math.floor(i / side);
          left = Math.min(left, x);
          top = Math.min(top, y);
          right = Math.max(right, x);
          bottom = Math.max(bottom, y);
          count++;
          for (let dy = -1; dy <= 1; dy++)
            for (let dx = -1; dx <= 1; dx++) {
              const nx = x + dx,
                ny = y + dy,
                next = ny * side + nx;
              if (nx >= 0 && ny >= 0 && nx < side && ny < side && different[next]) {
                different[next] = 0;
                stack.push(next);
              }
            }
        }
        if (count >= 5) boxes.push([left / side, top / side, (right + 1) / side, (bottom + 1) / side]);
      }
      return boxes;
    });
  }, modern);
  async function svgBoxes(svg, family) {
    return page.evaluate(
      ({ svg, family }) => {
        const doc = new DOMParser().parseFromString(svg, 'image/svg+xml');
        const art = document.importNode(doc.documentElement, true);
        art.setAttribute('width', '400');
        art.setAttribute('height', '400');
        document.body.append(art);
        try {
          const canvas = art.getBoundingClientRect();
          let objects;
          if (family === 'dawn') objects = art.querySelectorAll('[data-glyph]');
          else if (family === 'scout')
            objects = art.querySelectorAll(':scope > g[transform], :scope > g[filter]');
          else {
            const layer = art.querySelector('#gameplay-objects');
            objects = layer
              ? layer.children
              : [...art.children].filter((e) =>
                  /menhir|tiger|deer|aurochs|mammoth|fish|mushroom/i.test(e.id)
                );
          }
          return [...objects]
            .map((node) => {
              const b = node.getBoundingClientRect();
              return [
                (b.left - canvas.left) / canvas.width,
                (b.top - canvas.top) / canvas.height,
                (b.right - canvas.left) / canvas.width,
                (b.bottom - canvas.top) / canvas.height
              ];
            })
            .filter((b) => b[2] > b[0] && b[3] > b[1]);
        } finally {
          art.remove();
        }
      },
      { svg, family }
    );
  }
  // Outward quantization includes edge antialiasing and the stroke outside a vector's geometric bounds.
  function pack(boxes) {
    return boxes.map((b) =>
      b.map((coordinate, i) =>
        Math.max(0, Math.min(256, i < 2 ? Math.floor(coordinate * 256) - 1 : Math.ceil(coordinate * 256) + 1))
      )
    );
  }
  for (const [i, tile] of modern.entries()) {
    families.north[tile.id] = pack(north[i]);
    for (const [family, group] of [
      ['ink', 'TILES_ILLUSTRATED'],
      ['scout', 'TILES_DEBUG_SVG1']
    ]) {
      const file = path.join(catalog, group, tile.id + '.imageset', tile.id + '.svg');
      families[family][tile.id] = pack(await svgBoxes(await fs.readFile(file, 'utf8'), family));
    }
  }
  for (const tile of ancient) {
    const mask = await page.evaluate(async (svg) => {
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = 100;
      const ctx = canvas.getContext('2d');
      const image = new Image(),
        url = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
      try {
        image.src = url;
        await image.decode();
        ctx.drawImage(image, 0, 0, 100, 100);
      } finally {
        URL.revokeObjectURL(url);
      }
      const pixels = ctx.getImageData(0, 0, 100, 100).data;
      return Array.from({ length: 10000 }, (_, i) => Math.round(pixels[i * 4] / 20));
    }, terrainMask(tile));
    const artwork = paint(tile, mask);
    if (JSON.stringify(artwork.anchors) !== JSON.stringify(canonicalDawn[tile.id])) {
      throw Error('First Light painting does not match the stored anchors for ' + tile.id);
    }
    families.dawn[tile.id] = pack(await svgBoxes(artwork.svg, 'dawn'));
  }
  const lines = Object.entries(families).map(
    ([name, tiles]) =>
      '  "' +
      name +
      '": {\n' +
      Object.entries(tiles)
        .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
        .map(([id, boxes]) => '    ' + JSON.stringify(id) + ': ' + JSON.stringify(boxes))
        .join(',\n') +
      '\n  }'
  );
  const bytes = '{"version":1,"families":{\n' + lines.join(',\n') + '\n}}\n';
  if (args[0] === '--check') {
    if ((await fs.readFile(output, 'utf8')) !== bytes)
      throw Error('Painted clue resource differs. Regenerate it after changing artwork.');
  } else {
    await fs.writeFile(output, bytes);
  }
  console.log(
    'Checked ' +
      modern.length +
      ' modern and ' +
      ancient.length +
      ' original definitions in four artwork families.'
  );
} finally {
  await browser?.close();
  await new Promise((resolve) => server.close(resolve));
}
