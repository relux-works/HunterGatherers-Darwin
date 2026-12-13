import fs from 'node:fs/promises';
import path from 'node:path';

const skins = [
  { id: 'living-ink', namespace: 'TILES_ILLUSTRATED', extension: 'svg', suffix: '' },
  { id: 'scout-marks', namespace: 'TILES_DEBUG_SVG1', extension: 'svg', suffix: '' },
  { id: 'woodcut', namespace: 'TILES_RASTER', extension: 'png', suffix: '_384' },
  { id: 'first-light', namespace: 'TILES_DAWN', extension: 'png', suffix: '', early: true }
];

// Current native SVGs also supply full-resolution artwork for enlarged Woodcut tiles.
// Bundle the original default raster resolution; don't download three raster densities per tile.
export async function classicAssets(repoRoot) {
  const native = path.join(repoRoot, 'HunterGatherers-iOS/App/Assets/Assets.xcassets');
  const loadCatalog = async name => JSON.parse(await fs.readFile(path.join(repoRoot, 'Specs', name), 'utf8')).tiles;
  const [current, early] = await Promise.all([loadCatalog('tile_db_new.json'), loadCatalog('tile_db.json')]);
  const files = new Map();
  for (const skin of skins) {
    const folder = path.join(native, skin.namespace);
    const entries = await fs.readdir(folder, {withFileTypes: true});
    const names = new Set(entries.filter(e => e.isDirectory()).map(e => e.name));
    for (const {id} of skin.early ? early : current) {
      if (!/^[A-Z0-9_]+$/.test(id)) throw new Error('Invalid tile asset ID: ' + id);
      const asset = id + skin.suffix + '.imageset';
      if (!names.has(asset)) throw new Error('Missing native art: ' + skin.namespace + '/' + asset);
      const dir = path.join(folder, asset);
      const catalog = JSON.parse(await fs.readFile(path.join(dir, 'Contents.json'), 'utf8'));
      const original = catalog.images.find(i => i.idiom === 'universal')?.filename;
      if (!original || path.basename(original) !== original || path.extname(original) !== '.' + skin.extension) {
        throw new Error('Invalid catalog entry: ' + dir);
      }
      const bytes = await fs.readFile(path.join(dir, original));
      const key = 'classic/' + skin.id + '/' + id + '.' + skin.extension;
      if (files.has(key)) throw new Error('Duplicate native art: ' + key);
      files.set(key, bytes);
    }
  }
  return files;
}

// The native apps and PWA all consume the exact same enlarged northern plates.
export async function northernAssets(repoRoot) {
  const tiles = JSON.parse(await fs.readFile(path.join(repoRoot,'Specs/tile_db_new.json'),'utf8')).tiles;
  const dir = path.join(repoRoot,'HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_TUNDRA_DETAIL');
  const files = new Map();
  for(const {id} of tiles){
    if (!/^[A-Z0-9_]+$/.test(id)) throw Error('Invalid northern tile ID');
    const folder = path.join(dir,id+'.imageset');
    const entry = JSON.parse(await fs.readFile(path.join(folder,'Contents.json'),'utf8'));
    if(entry.images.length!==1 || entry.images[0].idiom!=='universal' || entry.images[0].filename!=='tile.png')
      throw Error('Invalid northern detail resource: '+id);
    const key='northern/'+id+'.png';
    if(files.has(key))throw Error('Duplicate northern tile ID: '+id);
    files.set(key,await fs.readFile(path.join(folder,'tile.png')));
  }
  return files;
}
