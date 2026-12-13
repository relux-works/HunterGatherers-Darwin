import fs from 'node:fs/promises';
import { createRequire } from 'node:module';

// Re-export the first-party vector at each standard Mac icon size. The original iOS
// illustration stays in its own asset slot. Use the same Playwright install as the web game.
const require = createRequire(new URL('../../Portable/package.json', import.meta.url));
const { chromium } = require('playwright');
const source = await fs.readFile(new URL('../../Portable/icons/mark.svg', import.meta.url), 'utf8');
const catalog = new URL('../../HunterGatherers-iOS/App/Assets/Assets.xcassets/AppIcon.appiconset/', import.meta.url);
const { images } = JSON.parse(await fs.readFile(new URL('Contents.json', catalog), 'utf8'));
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  const url = 'data:image/svg+xml;base64,' + Buffer.from(source).toString('base64');
  for (const slot of images.filter(entry => entry.idiom === 'mac')) {
    const points = parseInt(slot.size, 10);
    const scale = parseInt(slot.scale, 10);
    const size = points * scale;
    const encoded = await page.evaluate(async ({ url, size }) => {
      const image = new Image();
      image.src = url;
      await image.decode();
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = size;
      const context = canvas.getContext('2d');
      // Keep the square source inside a transparent desktop-icon margin.
      const inset = size * 0.09;
      const side = size - 2 * inset;
      context.beginPath();
      context.roundRect(inset, inset, side, side, side * 0.22);
      context.clip();
      context.drawImage(image, inset, inset, side, side);
      return canvas.toDataURL('image/png').split(',')[1];
    }, { url, size });
    await fs.writeFile(new URL(slot.filename, catalog), Buffer.from(encoded, 'base64'));
  }
} finally {
  await browser.close();
}
