import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {classicAssets,northernAssets} from '../../scripts/classic-assets.mjs';
import {classicSkins} from '../../visuals/classic-skins.js';

const root=fileURLToPath(new URL('../../../',import.meta.url));
test('the three complete native skins cover every New Horizons ID, preserving the original files', async () => {
  const {tiles}=JSON.parse(await fs.readFile(new URL('../../../Specs/tile_db_new.json',import.meta.url)));
  const assets=await classicAssets(root);
  assert.equal([...assets.keys()].filter(k=>!k.startsWith('classic/first-light/')).length,tiles.length*3);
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

// Preserve each old byte, including illustration source files, alternate scales,
// imageset declarations and the two independently versioned game catalogs.
test('adding First Light leaves all 973 historical illustration files and both authored catalogs intact', async () => {
  const sha = data => createHash('sha256').update(data).digest('hex');
  const native = root + '/HunterGatherers-iOS/App/Assets/Assets.xcassets/';
  const archives = ['TILES_RASTER','TILES_ILLUSTRATED','TILES_DEBUG_SVG1'];
  const manifest = [];
  async function visit(name) {
    for (const entry of await fs.readdir(native+name,{withFileTypes:true})) {
      const file = name + '/' + entry.name;
      if (entry.isDirectory()) await visit(file);
      if (entry.isFile()) manifest.push([file, sha(await fs.readFile(native+file))]);
    }
  }
  for(const name of archives) await visit(name);
  assert.equal(manifest.length,973);
  assert.equal(sha(manifest.sort(([a],[b])=>a<b?-1:a>b?1:0).map(([file,hash])=>hash+'  '+file+'\n').join('')),
    '6528a84fa1de6a1444d2619bc52a0bd12ca8c6062d6b23eab04763642bcd2e13');
  assert.equal(sha(await fs.readFile(root+'/Specs/tile_db.json')),
    '6536c8c0a561d0aa2b5a319f8715c01e7ed1943fae37dd9a512bcbdfa7f39eb6');
  assert.equal(sha(await fs.readFile(root+'/Specs/tile_db_new.json')),
    'b0c2cf4aed2e112a318407286eca93549e1691030a32991d8146a31fea50384e');
});

// Match each 95-catalog ID directly, including IDs also used by a different 97-catalog tile.
test('Ancient Trails publishes the original painted PNGs and retains the historical diagram', async () => {
  const {tiles}=JSON.parse(await fs.readFile(root+'/Specs/tile_db.json'));
  const all=await classicAssets(root);
  const dawn=[...all].filter(([key])=>key.startsWith('classic/first-light/'));
  assert.equal(dawn.length,95);
  assert.deepEqual(classicSkins('ancient-trails').map(s=>s.id),['first-light','trail-map']);
  assert.ok(!classicSkins('new-horizons').some(s=>s.id==='first-light'));
  const art=root+'/HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_DAWN/';
  const envelope=JSON.parse(await fs.readFile(root+'/Specs/first_light_anchors.json'));
  assert.equal(envelope.version,1);
  assert.deepEqual(Object.keys(envelope.tiles).sort(),tiles.map(t=>t.id).sort());
  let count=0,bytes=0;
  for(const t of tiles){
    const image=all.get('classic/first-light/'+t.id+'.png');
    assert.ok(image.equals(await fs.readFile(art+t.id+'.imageset/tile.png')),t.id);
    assert.deepEqual([...image.subarray(16,26)],[0,0,1,128,0,0,1,128,8,3],t.id);
    bytes+=image.length;
    const anchors=envelope.tiles[t.id];
    assert.deepEqual(Object.keys(anchors).sort(),t.connections.map(c=>String(c.id)).sort());
    for(const {x,y} of Object.values(anchors)){assert.ok(x>0 && x<1 && y>0 && y<1,t.id);count++;}
  }
  assert.equal(count,274);
  assert.ok(bytes<2*1024*1024, '95 offline paintings should fit within 2 MiB');
  assert.ok(!all.get('classic/first-light/START_01.png').equals(all.get('classic/woodcut/START_01.png')));
  assert.equal(all.has('classic/first-light/REG_LAKE_NWS_FISH2_01.png'),false);
  // The archival anchor for the northern bank was written over the southern bank.
  // Mask reachability from the actual original ports keeps its pair of mammoths separate.
  const sides=envelope.tiles.MEN_DOUBLE_MAMMOTH;
  assert.ok(sides['1'].x<.34 && sides['1'].y<.34);
  assert.ok(sides['2'].x>.5 && sides['2'].y>.5);
});

// The enlarged northern layer covers exactly the authored 97-tile catalog and never
// replaces the 144px historical resource, including for IDs shared with Ancient Trails.
test('northern offline detail matches the native plates and preserves its complete original archive', async () => {
  const tiles=JSON.parse(await fs.readFile(root+'/Specs/tile_db_new.json')).tiles;
  const assets=await northernAssets(root), native=root+'/HunterGatherers-iOS/App/Assets/Assets.xcassets/';
  assert.equal(assets.size,97);
  let bytes=0;
  const historical=[];
  for(const name of ['Contents.json',...tiles.flatMap(t=>['Contents.json','tile.png'].map(file=>t.id+'.imageset/'+file))].sort()){
    const data=await fs.readFile(native+'TILES_TUNDRA/'+name);
    historical.push(createHash('sha256').update(data).digest('hex')+'  '+name+'\n');
  }
  assert.equal(createHash('sha256').update(historical.join('')).digest('hex'),'35ad2e1f8af98d0dd5dedefb9f63dae2833667b5e26bdc5274051b0f0793e4ca');
  for(const t of tiles){
    const detail=assets.get('northern/'+t.id+'.png');
    assert.ok(detail.equals(await fs.readFile(native+'TILES_TUNDRA_DETAIL/'+t.id+'.imageset/tile.png')),t.id);
    assert.deepEqual([...detail.subarray(16,26)],[0,0,1,176,0,0,1,176,8,3],t.id);
    bytes+=detail.length;
  }
  assert.ok(bytes<3*1024*1024);
  assert.equal(assets.has('northern/REG_GRASS_PURE_01.png'),false);
});

// Different DEFLATE streams can encode the same pixels. A change to a real input tile,
// a damaged CRC or a truncated PNG must still be rejected before the PWA is published.
test('the canonical northern preview tolerates compression differences but detects stale and malformed art', async () => {
  const {assertNorthernPreview,northernPreviewAtlas}=await import('../../scripts/northern-preview.mjs');
  const {crc32}=await import('../../../.scripts/assets/first-light/indexed-png.mjs');
  const {deflateSync,inflateSync}=await import('node:zlib');
  const original=await fs.readFile(root+'/Portable/northern-preview.png');
  const tiles=await northernAssets(root),expected=northernPreviewAtlas(tiles);
  assertNorthernPreview(original,expected);
  const chunks=[original.subarray(0,8)];
  for(let i=8;i<original.length;){
    const len=original.readUInt32BE(i),next=i+len+12;
    if(original.toString('ascii',i+4,i+8)==='IDAT'){
      const data=deflateSync(inflateSync(original.subarray(i+8,next-4)),{level:0});
      const chunk=Buffer.alloc(data.length+12);
      chunk.writeUInt32BE(data.length);chunk.write('IDAT',4);data.copy(chunk,8);
      chunk.writeUInt32BE(crc32(chunk.subarray(4,-4)),chunk.length-4);chunks.push(chunk);
    }else chunks.push(original.subarray(i,next));
    i=next;
  }
  const recompressed=Buffer.concat(chunks);
  assert.equal(original.equals(recompressed),false);
  assertNorthernPreview(original,recompressed);
  const badCRC=Buffer.from(original);badCRC[badCRC.length-1]^=1;
  assert.throws(()=>assertNorthernPreview(badCRC,expected),/Invalid indexed northern PNG/);
  assert.throws(()=>assertNorthernPreview(original.subarray(0,-12),expected),/Invalid indexed northern PNG/);
  tiles.set('northern/START_01.png',tiles.get('northern/REG_FOREST_WNE_MENHIR_TIGER_01.png'));
  assert.throws(()=>assertNorthernPreview(original,northernPreviewAtlas(tiles)),/Stale northern preview/);
});
