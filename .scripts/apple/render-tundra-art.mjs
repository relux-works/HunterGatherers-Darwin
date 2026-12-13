import fs from 'node:fs/promises';
import { createServer } from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

// Re-export the same original terrain paintings used by the web client into native image sets.
// Run npm ci in Portable and npx playwright install chromium first.
const root = fileURLToPath(new URL('../../', import.meta.url));
const require = createRequire(path.join(root, 'Portable/package.json'));
const { chromium } = require('playwright');
const modules = new Map();
for (const name of ['art.js','northern-ink.js'])
  modules.set('/'+name,await fs.readFile(path.join(root,'Portable/visuals',name)));
const catalog = JSON.parse(await fs.readFile(path.join(root, 'Specs/tile_db_new.json'))).tiles;
const output = path.join(root, 'HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_TUNDRA');
const server = createServer((req, res) => {
  if (modules.has(req.url)) { res.setHeader('content-type', 'text/javascript'); res.end(modules.get(req.url)); }
  else { res.setHeader('content-type','text/html'); res.end('<!doctype html><meta charset="utf-8">'); }
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
let browser;
try {
  browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto('http://127.0.0.1:'+server.address().port);
  const info = {author:'xcode',version:1};
  await fs.mkdir(output,{recursive:true});
  await fs.writeFile(path.join(output,'Contents.json'),JSON.stringify({info,properties:{'provides-namespace':true}},null,2)+'\n');
  for(const tile of catalog) {
    if(!/^[A-Z0-9_]+$/.test(tile.id)) throw Error('Invalid tile ID');
    const data = await page.evaluate(async t=>(await import('/art.js')).tileArtwork(t,144).toDataURL('image/png').split(',')[1],tile);
    const dir = path.join(output,tile.id+'.imageset');
    await fs.mkdir(dir,{recursive:true});
    await fs.writeFile(path.join(dir,'tile.png'),Buffer.from(data,'base64'));
    await fs.writeFile(path.join(dir,'Contents.json'),JSON.stringify({images:[{filename:'tile.png',idiom:'universal'}],info},null,2)+'\n');
  }
  console.log('Exported '+catalog.length+' native northern tile paintings.');
} finally { await browser?.close(); server.closeAllConnections(); server.close(); }
