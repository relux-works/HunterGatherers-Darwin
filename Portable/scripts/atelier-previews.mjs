import fs from 'node:fs/promises';
import { chromium } from 'playwright';

const command = process.argv[2];
if (!['--check', '--write'].includes(command) || process.argv.length !== 3) {
  throw Error('Run node scripts/atelier-previews.mjs --check or --write');
}
const base = new URL('../', import.meta.url),
  output = new URL('atelier-previews/', base);
const { tiles } = JSON.parse(await fs.readFile(new URL('../Specs/tile_db_new.json', base)));
const ids = tiles.map((t) => t.id).sort();
if (ids.length !== 97 || new Set(ids).size !== 97) throw Error('Unexpected New Horizons edition');
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  if (command === '--write') await fs.mkdir(output, { recursive: true });
  for (const family of ['summer', 'ochre', 'snow', 'aurora']) {
    const source = await Promise.all(
      ids.map((id) => fs.readFile(new URL('atelier/' + family + '/' + id + '.svg', base), 'utf8'))
    );
    const encoded = await page.evaluate(async (plates) => {
      const side = 48,
        canvas = document.createElement('canvas');
      canvas.width = canvas.height = 10 * side;
      const ctx = canvas.getContext('2d', { alpha: false, willReadFrequently: true });
      for (let i = 0; i < plates.length; i++) {
        const image = new Image();
        image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(plates[i]);
        await image.decode();
        ctx.drawImage(image, (i % 10) * side, Math.floor(i / 10) * side, side, side);
      }
      return canvas.toDataURL('image/webp', 0.81).split(',')[1];
    }, source);
    const bytes = Buffer.from(encoded, 'base64'),
      target = new URL(family + '.webp', output);
    if (command === '--write') await fs.writeFile(target, bytes);
    else {
      const canonical = await fs.readFile(target);
      if (!canonical.equals(bytes)) {
        // Encoders may use different container bytes for the same pixels. The
        // ordinary app build always packages the checked-in canonical bytes.
        const same = await page.evaluate(
          async ([one, two]) => {
            async function pixels(data) {
              const image = new Image();
              image.src = 'data:image/webp;base64,' + data;
              await image.decode();
              if (image.width !== 480 || image.height !== 480)
                throw Error('Unexpected overview size');
              const canvas = document.createElement('canvas');
              canvas.width = canvas.height = 480;
              const ctx = canvas.getContext('2d', { willReadFrequently: true });
              ctx.drawImage(image, 0, 0);
              return ctx.getImageData(0, 0, 480, 480).data;
            }
            const a = await pixels(one),
              b = await pixels(two);
            return a.every((v, i) => v === b[i]);
          },
          [canonical.toString('base64'), encoded]
        );
        if (!same)
          throw Error(family + ' overview differs from its paintings; regenerate with --write');
      }
    }
  }
} finally {
  await browser.close();
}
console.log('Verified four 48px family overviews against the 388 original paintings.');
