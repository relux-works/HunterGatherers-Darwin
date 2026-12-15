import { t } from '../locale.js';
import { readImage, cachedImage, imageFailed } from './tile-images.js';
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

const cellSide = 48;
const sheetSide = 10 * cellSide;
const sheetOptions = { sourceSide: sheetSide };
const foreground = { priority: true };
const background = { background: true };
const cellsBySurface = new WeakMap();
let cellIndex;
export function indexSeasonalTiles(tiles) {
  const ids = tiles.map((tile) => tile.id).sort();
  cellIndex =
    ids.length === 97 && new Set(ids).size === 97 ? new Map(ids.map((id, i) => [id, i])) : null;
}
function sheetURL(scheme) {
  return new URL('../atelier-previews/' + scheme + '.webp', import.meta.url).href;
}
function sheet(scheme, redraw) {
  // A single prioritized overview shares the ordinary pixel budget; no unbounded
  // second image store, and no wait behind the detailed tile decode queue.
  return readImage(sheetURL(scheme), sheetSide, redraw, false, sheetOptions);
}
function overviewCell(image, scheme, id) {
  const i = cellIndex?.get(id);
  if (!image || i === undefined) return null;
  let cells = cellsBySurface.get(image);
  if (!cells) {
    cells = new Map();
    cellsBySurface.set(image, cells);
  }
  if (!cells.has(id))
    cells.set(
      id,
      paintedSurface(
        {
          source: image,
          left: (i % 10) * cellSide,
          top: Math.floor(i / 10) * cellSide,
          side: cellSide
        },
        scheme
      )
    );
  return cells.get(id);
}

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
function artwork(url, pixels, sizes, redraw, limit = Infinity, priority = false) {
  const size = sizeFor(pixels, sizes, limit);
  return (
    readImage(url, size, redraw, true, priority ? foreground : background) ||
    cachedImage(url, size, sizes)
  );
}

function validAnchors(definition) {
  const sites = anchors?.[definition.id];
  return sites && definition.connections.every((c) => c.type === 'LAKE' || sites[c.id]);
}

export function primeSeason(scheme, redraw) {
  if (!seasons.includes(scheme)) return;
  prepareAtelier(redraw);
  return sheet(scheme, redraw);
}

// Before a sheet arrives, keep one coherent look for the whole viewport. Even a
// stalled sheet cannot hold up an exact set of already decoded individual paintings.
export function presentedSeason(requested, previous, visible, definitions, pixels, limit, redraw) {
  if (!requested) return null;
  const overview = primeSeason(requested, redraw);
  if (anchors && cellIndex && overview) return requested;
  if (anchors) {
    let resolved = true;
    const size = sizeFor(pixels, tileSizes, limit);
    for (const tile of visible) {
      const def = definitions.get(tile.id);
      if (!def || !validAnchors(def)) continue;
      const url = tileURL(requested, tile.id);
      if (!artwork(url, pixels, tileSizes, redraw, limit) && !imageFailed(url, size))
        resolved = false;
    }
    if (resolved) return requested;
  }
  return previous !== requested &&
    previous &&
    cachedImage(sheetURL(previous), sheetSide, [sheetSide])
    ? previous
    : null;
}

export function atelierTile(scheme, definition, pixels, redraw, boardLimit) {
  const limit = boardLimit ?? 400;
  if (!validAnchors(definition)) return null;
  const url = tileURL(scheme, definition.id);
  const overview = overviewCell(sheet(scheme, redraw), scheme, definition.id);
  if (overview && pixels <= cellSide) return overview;
  const image = artwork(url, pixels, tileSizes, redraw, limit, boardLimit === undefined);
  if (image) return paintedSurface(image, scheme);
  return imageFailed(url, sizeFor(pixels, tileSizes, limit)) ? null : overview;
}

// The caller has already checked the identity of the paint used for that tile.
export function seasonalAnchors(id) {
  return anchors?.[id];
}

export function atelierFigure(scheme, role, seat, pixels, redraw) {
  const name = tokenPath(scheme, role, seat);
  return name
    ? artwork(
        new URL(name.slice('atelier/'.length), base).href,
        pixels,
        figureSizes,
        redraw,
        Infinity,
        true
      )
    : null;
}
export function winterOverlay(scheme, pixels, redraw, limit) {
  return coldSeason(scheme)
    ? artwork(
        new URL('overlays/winter-camp.svg', base).href,
        pixels,
        tileSizes,
        redraw,
        limit,
        true
      )
    : null;
}
