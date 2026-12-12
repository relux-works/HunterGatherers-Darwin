import fs from 'node:fs/promises';
import path from 'node:path';

const skins = [
  { id: 'living-ink', namespace: 'TILES_ILLUSTRATED', extension: 'svg', suffix: '' },
  { id: 'scout-marks', namespace: 'TILES_DEBUG_SVG1', extension: 'svg', suffix: '' },
  { id: 'woodcut', namespace: 'TILES_RASTER', extension: 'png', suffix: '_384' }
];

// Current native SVGs also supply full-resolution artwork for enlarged Woodcut tiles.
// Bundle the original default raster resolution; don't download three raster densities per tile.
export async function classicAssets(repoRoot) {
  const native = path.join(repoRoot, 'HunterGatherers-iOS/App/Assets/Assets.xcassets');
  const {tiles} = JSON.parse(await fs.readFile(path.join(repoRoot, 'Specs/tile_db_new.json'), 'utf8'));
  const files = new Map();
  for (const skin of skins) {
    const folder = path.join(native, skin.namespace);
    const entries = await fs.readdir(folder, {withFileTypes: true});
    const names = new Set(entries.filter(e => e.isDirectory()).map(e => e.name));
    for (const {id} of tiles) {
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
