import fs from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const portable = new URL('../', import.meta.url);
const destination = new URL('atelier-clues.json', portable);
const args = process.argv.slice(2);
if (args.length !== 1 || !['--write', '--check'].includes(args[0])) {
  throw Error('Run node scripts/atelier-clues.mjs --write or --check.');
}
const { tiles } = JSON.parse(await fs.readFile(new URL('../Specs/tile_db_new.json', portable)));
const ids = tiles.map((tile) => tile.id).sort();
const browser = await chromium.launch();
const families = {};
try {
  const page = await browser.newPage();
  for (const scheme of ['summer', 'ochre', 'snow', 'aurora']) {
    const rows = [];
    for (const id of ids) {
      const file = new URL('atelier/' + scheme + '/' + id + '.svg', portable);
      const source = await fs.readFile(file, 'utf8');
      const boxes = await page.evaluate(async (source) => {
        const original = new DOMParser().parseFromString(source, 'image/svg+xml').documentElement;
        if (original.getAttribute('viewBox') !== '0 0 400 400')
          throw Error('Unexpected artwork viewport');
        const scoring = original.querySelector('#scoring'),
          defs = original.querySelector('defs');
        if (!scoring || !defs) throw Error('Missing scoring layer');
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 400;
        const ctx = canvas.getContext('2d', { willReadFrequently: true });
        const boxes = [];
        for (const mark of scoring.children) {
          const root = original.cloneNode(false),
            layer = scoring.cloneNode(false);
          layer.append(mark.cloneNode(true));
          root.append(defs.cloneNode(true), layer);
          const url = URL.createObjectURL(
            new Blob([new XMLSerializer().serializeToString(root)], { type: 'image/svg+xml' })
          );
          try {
            const image = new Image();
            image.src = url;
            await image.decode();
            ctx.clearRect(0, 0, 400, 400);
            ctx.drawImage(image, 0, 0, 400, 400);
            const bytes = ctx.getImageData(0, 0, 400, 400).data;
            let left = 400,
              top = 400,
              right = 0,
              bottom = 0;
            for (let i = 3; i < bytes.length; i += 4) {
              if (bytes[i] < 8) continue;
              const p = (i - 3) / 4,
                x = p % 400,
                y = Math.floor(p / 400);
              left = Math.min(left, x);
              top = Math.min(top, y);
              right = Math.max(right, x + 1);
              bottom = Math.max(bottom, y + 1);
            }
            if (right <= left || bottom <= top) throw Error('Empty printed mark');
            boxes.push([
              Math.floor((left * 256) / 400),
              Math.floor((top * 256) / 400),
              Math.ceil((right * 256) / 400),
              Math.ceil((bottom * 256) / 400)
            ]);
          } finally {
            URL.revokeObjectURL(url);
          }
        }
        return boxes;
      }, source);
      rows.push('    ' + JSON.stringify(id) + ': ' + JSON.stringify(boxes));
    }
    families[scheme] = '  ' + JSON.stringify(scheme) + ': {\n' + rows.join(',\n') + '\n  }';
  }
} finally {
  await browser.close();
}
const expected = '{"version":1,"families":{\n' + Object.values(families).join(',\n') + '\n}}\n';
if (args[0] === '--write') await fs.writeFile(destination, expected);
else if ((await fs.readFile(destination, 'utf8')) !== expected)
  throw Error('The active control geometry differs from the original artwork');
console.log('Verified four complete 97-tile scoring layers in ' + fileURLToPath(destination));
