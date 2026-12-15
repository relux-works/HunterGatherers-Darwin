import { t } from '../locale.js';
import { readImage, cachedImage } from './tile-images.js';
import { loadClueFamilyFile, paintedSurface } from './painted-clues.js';

export const seasons = ['summer', 'ochre', 'snow', 'aurora'];
const colours = ['yellow', 'red', 'green', 'blue', 'violet'];
const roles = ['hunter', 'fisher', 'gatherer', 'hut'];
const tileSizes = [64, 96, 144, 192, 224, 288, 400, 560, 768];
const figureSizes = [48, 96, 160, 256, 384];
const base = new URL('../atelier/', import.meta.url);

// The shared 8-megapixel LRU also serves the hand, overlay and figures. Cap
// the visible tile working set so steady-state frames never evict their own paintings.
export function boardSamplingLimit(tileCount) {
  return Math.sqrt((5 * 1024 * 1024) / Math.max(1, tileCount));
}
function sizeFor(pixels, sizes, limit) {
  let nearest = sizes[0];
  for (const size of sizes) {
    if (size > limit) break;
    nearest = size;
    if (size >= pixels) break;
  }
  return nearest;
}
export const seasonName = (scheme) => t('skin.' + scheme);
export const coldSeason = (scheme) => scheme === 'snow' || scheme === 'aurora';
export const tokenPath = (scheme, role, seat) =>
  seasons.includes(scheme) && roles.includes(role) && colours[seat]
    ? 'atelier/tokens/' + scheme + '-' + role + '-' + colours[seat] + '.svg'
    : null;
export const seasonWildlife = (scheme, kind) =>
  ['tiger', 'fish', 'riverfish'].includes(kind)
    ? t('wildlife.' + scheme + '.' + kind)
    : t('animal.' + kind);

let anchors,
  pending,
  retryAt = 0;
function normalize(source) {
  const tiles = Object.create(null);
  for (const [id, tile] of Object.entries(source || {})) {
    if (!Array.isArray(tile?.features)) continue;
    const points = Object.create(null);
    for (const f of tile.features) {
      if (
        !Number.isInteger(f?.connection_id) ||
        f.connection_id < 0 ||
        f.connection_id in points ||
        !Number.isFinite(f.x) ||
        f.x < 0 ||
        f.x > 1 ||
        !Number.isFinite(f.y) ||
        f.y < 0 ||
        f.y > 1 ||
        !Number.isFinite(f.size) ||
        f.size < 0.2 ||
        f.size > 0.34
      )
        break;
      // The author measured from the artwork edge. Tiles occupy 0.008…0.992 of the board lattice.
      points[f.connection_id] = {
        x: 0.008 + 0.984 * f.x,
        y: 0.008 + 0.984 * f.y,
        size: 0.984 * f.size
      };
    }
    if (Object.keys(points).length === tile.features.length) tiles[id] = points;
  }
  return tiles;
}

export function prepareAtelier(redraw) {
  if (anchors || pending || Date.now() < retryAt) return;
  pending = (async () => {
    try {
      const response = await fetch(new URL('anchors.json', base));
      if (!response.ok) throw Error('Artwork anchors unavailable');
      const points = normalize(await response.json());
      if (!Object.keys(points).length) throw Error('Artwork anchors unavailable');
      anchors = points;
      redraw();
    } catch {
      retryAt = Date.now() + 15000;
    } finally {
      pending = null;
    }
  })();
  void loadClueFamilyFile('atelier-clues.json', seasons, redraw);
}

function tileURL(scheme, id) {
  return new URL(scheme + '/' + encodeURIComponent(id) + '.svg', base).href;
}
function artwork(url, pixels, sizes, redraw, limit = Infinity) {
  const size = sizeFor(pixels, sizes, limit);
  return readImage(url, size, redraw, true) || cachedImage(url, size, sizes);
}

export function atelierTile(scheme, definition, pixels, redraw, limit = 400) {
  if (!anchors) prepareAtelier(redraw);
  const points = anchors?.[definition.id];
  if (!points || !definition.connections.every((c) => c.type === 'LAKE' || points[c.id]))
    return null;
  const image = artwork(tileURL(scheme, definition.id), pixels, tileSizes, redraw, limit);
  return image && paintedSurface(image, scheme);
}
export function displayedAtelierAnchors(scheme, id) {
  return anchors?.[id] && cachedImage(tileURL(scheme, id), 192, tileSizes)
    ? anchors[id]
    : undefined;
}
export function atelierFigure(scheme, role, seat, pixels, redraw) {
  const name = tokenPath(scheme, role, seat);
  return name
    ? artwork(new URL(name.slice('atelier/'.length), base).href, pixels, figureSizes, redraw)
    : null;
}
export function winterOverlay(scheme, pixels, redraw, limit) {
  return coldSeason(scheme)
    ? artwork(new URL('overlays/winter-camp.svg', base).href, pixels, tileSizes, redraw, limit)
    : null;
}
