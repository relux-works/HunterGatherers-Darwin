import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {classicAssets} from '../../scripts/classic-assets.mjs';
import {classicSkins} from '../../visuals/classic-skins.js';

const root=fileURLToPath(new URL('../../../',import.meta.url));
test('the three complete native skins cover every New Horizons ID, preserving the original files', async () => {
  const {tiles}=JSON.parse(await fs.readFile(new URL('../../../Specs/tile_db_new.json',import.meta.url)));
  const assets=await classicAssets(root);
  assert.equal(assets.size,tiles.length*3);
  assert.deepEqual(classicSkins('new-horizons').map(s=>s.id),['woodcut','living-ink','scout-marks','trail-map']);
  for (const tile of tiles) {
    for (const [skin,namespace,extension,suffix] of [
      ['woodcut','TILES_RASTER','png','_384'],
      ['living-ink','TILES_ILLUSTRATED','svg',''],
      ['scout-marks','TILES_DEBUG_SVG1','svg','']
    ]) {
      const file=tile.id+suffix;
      const native=await fs.readFile(root+'/HunterGatherers-iOS/App/Assets/Assets.xcassets/'+namespace+'/'+file+'.imageset/'+file+'.'+extension);
      const packed=assets.get('classic/'+skin+'/'+tile.id+'.'+extension);
      assert.ok(packed?.equals(native),skin+': '+tile.id);
      if (extension==='png') {
        assert.equal(packed.readUInt32BE(16),384);
        assert.equal(packed.readUInt32BE(20),384);
      }
    }
  }
});

test('the older 95-definition pack advertises a renderer that covers the whole historical deck', () => {
  assert.deepEqual(classicSkins('ancient-trails').map(s=>s.id),['trail-map']);
});
