import { paintedSurface } from './painted-clues.js';
import { readImage } from './tile-images.js';

// Each catalog owns its art choices. A shared ID can describe different land in another deck.
const currentStyles = Object.freeze([
  { id: 'woodcut', name: 'Woodcut' }, { id: 'living-ink', name: 'Living Ink' },
  { id: 'scout-marks', name: 'Scout Marks' }, { id: 'trail-map', name: 'Trail Map' }
].map(Object.freeze));
const earlyStyles = Object.freeze([Object.freeze({ id: 'first-light', name: 'First Light' }), currentStyles[currentStyles.length - 1]]);
export function classicSkins(deck = 'new-horizons') {
  return deck === 'ancient-trails' ? earlyStyles : currentStyles;
}

const trailCache = new WeakMap();
const edgeNames = 'NESW';
const colors = { GRASS: '#cfb551', GRASSLAND: '#cfb551', FOREST: '#539769',
  RIVER: '#5486ae', RIVER_SEGMENT: '#5486ae', RIVER_SYSTEM: '#5486ae', LAKE: '#65acb6' };

function slotRect(side, lane) {
  switch (side) {
    case 0: return [lane * 32, 0, 32, 14.4];
    case 1: return [81.6, lane * 32, 14.4, 32];
    case 2: return [(2-lane) * 32, 81.6, 32, 14.4];
    case 3: return [0, (2-lane) * 32, 14.4, 32];
  }
}

function terrainSlots(keys) {
  const result = [];
  for (const key of keys) {
    const [direction, name] = key.split('_');
    const side = edgeNames.indexOf(direction);
    if (side < 0) continue;
    const lanes = name ? [{LEFT:0, CENTER:1, RIVER:1, RIGHT:2}[name]] : [0,1,2];
    for (const lane of lanes) result.push(slotRect(side,lane));
  }
  return result;
}

// The Trail Map prints a clue at the mean of its actual edge slots when no artist anchor exists.
export function trailMapAnchor(connection, boxes = terrainSlots(connection.connects)) {
  if (!boxes.length) return { x: 0.5, y: 0.5 };
  return {
    x: boxes.reduce((sum,b) => sum+b[0]+b[2]/2,0) / boxes.length / 96,
    y: boxes.reduce((sum,b) => sum+b[1]+b[3]/2,0) / boxes.length / 96
  };
}

function trailMap(tile) {
  if (trailCache.has(tile)) return trailCache.get(tile);
  const surface = document.createElement('canvas');
  surface.width = surface.height = 192;
  const c = surface.getContext('2d');
  c.scale(2,2);
  c.fillStyle = '#d1d1c5';
  c.fillRect(0,0,96,96);
  for (let side=0;side<4;side++) {
    c.fillStyle = colors[tile.edges[edgeNames[side]]];
    for (let lane=0;lane<3;lane++) c.fillRect(...slotRect(side,lane));
  }
  c.fillStyle = '#e9e9df';
  c.fillRect(28.8,28.8,38.4,38.4);
  for (const connection of tile.connections) {
    const boxes = terrainSlots(connection.connects);
    c.fillStyle = colors[connection.type];
    c.globalAlpha = .55;
    for (const box of boxes) c.fillRect(...box);
    c.globalAlpha = 1;
    const anchor = tile.visual_anchors?.features?.find(a => a.connection_id === connection.id);
    // More than one historical connection may own the same edge. Draw each path from
    // its actual ports and anchor so the older set remains playable at every rotation.
    const point = anchor || trailMapAnchor(connection, boxes);
    const center = [96*point.x, 96*point.y];
    c.strokeStyle = colors[connection.type]; c.lineWidth = 2.2;
    for (const [x,y,w,h] of boxes) {
      c.beginPath(); c.moveTo(x+w/2,y+h/2); c.lineTo(...center); c.stroke();
    }
    const assets = connection.assets || {};
    const symbols = (assets.animals || []).map(animal => ({ MAMMOTH:'M', AUROCHS:'A', DEER:'D', TIGER:'T' })[animal]);
    if (assets.fish) symbols.push('◈'+assets.fish);
    if (assets.mushrooms) symbols.push('♠'+assets.mushrooms);
    if (assets.menhir) symbols.push('▲');
    if (symbols.length) {
      const label = symbols.join(' ');
      c.font = 'bold 7px system-ui,sans-serif'; c.textAlign = 'center'; c.textBaseline = 'middle';
      const w=c.measureText(label).width+4, x=Math.min(96-w/2,Math.max(w/2,center[0]));
      c.fillStyle='#f9f8e9'; c.fillRect(x-w/2,center[1]-4.5,w,9);
      c.fillStyle='#263a33'; c.fillText(label,x,center[1]);
    }
  }
  c.strokeStyle = '#716f5d'; c.lineWidth=1; c.strokeRect(.5,.5,95,95);
  trailCache.set(tile,surface);
  return surface;
}

export function classicTile(definition,{deck='new-horizons',skin='woodcut',onReady,pixelSize=0} = {}) {
  if (skin === 'trail-map') return trailMap(definition);
  if (deck === 'ancient-trails') {
    const url = new URL('../classic/first-light/' + encodeURIComponent(definition.id) + '.png', import.meta.url).href;
    const size = [96,192,384].find(n => n >= (pixelSize || 192)) || 384;
    const image = readImage(url, size, onReady);
    return image ? paintedSurface(image, 'dawn') : trailMap(definition);
  }
  const style = currentStyles.find(s=>s.id===skin)?.id || 'woodcut';
  // The vector source is identical to the native Woodcut raster authoring source.
  // Request it when a zoomed tile exceeds the bundled 384px original raster's density.
  const source = style === 'woodcut' && pixelSize > 384 ? 'living-ink' : style;
  const suffix = source === 'woodcut' ? '.png' : '.svg';
  const url = new URL('../classic/'+source+'/'+encodeURIComponent(definition.id)+suffix,import.meta.url).href;
  const size = [96,192,384,768,1152].find(n => n >= (pixelSize || 192)) || 1152;
  const image = readImage(url, size, onReady);
  return image ? paintedSurface(image, style === 'scout-marks' ? 'scout' : 'ink') : trailMap(definition);
}
