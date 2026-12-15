import { paintedSurface } from './painted-clues.js';
const images = new Map();
const pixelBudget = 8 * 1024 * 1024;
let cachedPixels = 0;
const waiting = [];
const urgent = [];
let active = 0,
  background = 0;
function release() {
  while (active < 3) {
    // At most two seasonal board plates may occupy all their time waiting for
    // storage. The existing third slot stays available for the hand and figures.
    const index = waiting.findIndex((job) => !job.background || background < 2);
    const job = urgent.shift() || (index >= 0 ? waiting.splice(index, 1)[0] : null);
    if (!job) return;
    active++;
    if (job.background) background++;
    job.load();
  }
}

// A smaller decoded surface from the same vector keeps a zoom transition continuous.
export function cachedImage(url, pixels, sizes) {
  let nearest,
    distance = Infinity;
  for (const size of sizes) {
    const surface = images.get(size + '/' + url)?.surface;
    const delta = Math.abs(size - pixels);
    if (surface && delta < distance) {
      nearest = surface;
      distance = delta;
    }
  }
  return nearest;
}

export function imageFailed(url, size) {
  return Boolean(images.get(size + '/' + url)?.failedAt);
}

// Scale on first decode. A zoomed-out board can contain the entire deck on screen;
// retaining every tile at maximum zoom resolution would waste mobile graphics memory.
export function readImage(url, size, onReady, limited = false, options) {
  const key = size + '/' + url;
  let entry = images.get(key);
  if (entry?.surface) {
    images.delete(key);
    images.set(key, entry);
    return entry.surface;
  }
  if (!entry || (entry.failedAt && Date.now() - entry.failedAt > 15000)) {
    entry = { surface: null, failedAt: 0, callbacks: new Set() };
    images.set(key, entry);
    const load = () => {
      const img = new Image(size, size);
      const complete = () => {
        for (const render of entry.callbacks) render();
        entry.callbacks.clear();
        if (limited) {
          active--;
          if (options?.background) background--;
          release();
        }
      };
      img.decoding = 'async';
      img.onerror = () => {
        entry.failedAt = Date.now();
        complete();
      };
      img.onload = () => {
        if (
          options?.sourceSide &&
          (img.naturalWidth !== options.sourceSide || img.naturalHeight !== options.sourceSide)
        ) {
          img.onerror();
          return;
        }
        const surface = document.createElement('canvas');
        surface.width = surface.height = size;
        const ctx = surface.getContext('2d');
        ctx.drawImage(img, 0, 0, size, size);
        entry.surface = surface;
        cachedPixels += size * size;
        for (const [otherKey, item] of images) {
          if (cachedPixels <= pixelBudget) break;
          if (otherKey !== key && item.surface) {
            images.delete(otherKey);
            cachedPixels -= item.surface.width * item.surface.height;
          }
        }
        complete();
      };
      img.src = url;
    };
    if (limited) {
      (options?.priority ? urgent : waiting).push({
        load,
        background: Boolean(options?.background)
      });
      release();
    } else load();
  }
  if (!entry.failedAt && onReady) entry.callbacks.add(onReady);
  return null;
}

const northernRects = new Map();
let northernAtlas;
let northernAtlasFailed = false;
export function loadNorthernPreview(tiles, onReady) {
  const side = 108,
    columns = 10;
  const ids = tiles.map((tile) => tile.id).sort();
  const image = new Image();
  image.decoding = 'async';
  image.onload = () => {
    if (image.naturalWidth !== 1080 || image.naturalHeight !== 1080) {
      northernAtlasFailed = true;
      onReady();
      return;
    }
    northernAtlas = image;
    ids.forEach((id, index) =>
      northernRects.set(id, {
        source: image,
        left: (index % columns) * side,
        top: Math.floor(index / columns) * side,
        side
      })
    );
    onReady();
  };
  image.onerror = () => {
    northernAtlasFailed = true;
    onReady();
  };
  image.src = new URL('../northern-preview.png', import.meta.url).href;
}

// Overview cells are source rectangles of one small atlas. Detailed surfaces share
// the existing decoded-pixel budget with Classic. Neither path paints a full-size tile in a frame.
export function northernTile(definition, pixelSize = 144, onReady, preview, archive) {
  const atlasCell = northernAtlas && northernRects.get(definition.id);
  if (pixelSize <= 144) {
    if (!atlasCell && northernAtlasFailed) return archive(definition, pixelSize);
    return paintedSurface(atlasCell || preview(definition, 48), 'north');
  }
  const size = pixelSize <= 192 ? 192 : pixelSize <= 288 ? 288 : 432;
  const url = new URL('../northern/' + encodeURIComponent(definition.id) + '.png', import.meta.url)
    .href;
  const surface = readImage(url, size, onReady, true);
  if (surface) return paintedSurface(surface, 'north');
  return images.get(size + '/' + url)?.failedAt
    ? archive(definition, 144)
    : paintedSurface(atlasCell || preview(definition, 48), 'north');
}
