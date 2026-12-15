// Display metadata belongs to the actual painted surface. A missing optional image
// can render a Trail Map or an early northern drawing with different marks.
const surfaces = new WeakMap();
const families = new Map();

export function paintedSurface(surface, family) {
  surfaces.set(surface, family);
  return surface;
}

// Rectangles use outward-rounded bounds in the unrotated painting's 256-unit grid.
// The board draws a 0.984-wide image inset by 0.008 in each tile.
function rotateBox([left, top, right, bottom], turn) {
  let x = 0.008 + (0.984 * (left + right)) / 512;
  let y = 0.008 + (0.984 * (top + bottom)) / 512;
  for (let i = 0; i < turn; i++) [x, y] = [1 - y, x];
  const halfWidth = (0.984 * (right - left)) / 512;
  const halfHeight = (0.984 * (bottom - top)) / 512;
  return {
    x,
    y,
    halfWidth: turn % 2 ? halfHeight : halfWidth,
    halfHeight: turn % 2 ? halfWidth : halfHeight,
    radius: 0
  };
}

export function decodePaintedClues(resource, names = ['north', 'ink', 'scout', 'dawn']) {
  if (
    resource?.version !== 1 ||
    !resource.families ||
    typeof resource.families !== 'object' ||
    Array.isArray(resource.families)
  )
    return undefined;
  const result = new Map();
  for (const family of names) {
    const source = resource.families[family];
    if (!source || typeof source !== 'object' || Array.isArray(source)) continue;
    const tiles = new Map();
    for (const [id, boxes] of Object.entries(source)) {
      if (
        !Array.isArray(boxes) ||
        !boxes.every(
          (box) =>
            Array.isArray(box) &&
            box.length === 4 &&
            box.every((n) => Number.isInteger(n) && n >= 0 && n <= 256) &&
            box[0] < box[2] &&
            box[1] < box[3]
        )
      )
        continue;
      tiles.set(
        id,
        [0, 1, 2, 3].map((turn) => boxes.map((box) => rotateBox(box, turn)))
      );
    }
    result.set(family, tiles);
  }
  return result;
}

export async function loadClueFamilyFile(filename, names, redraw) {
  try {
    const response = await fetch(new URL('../data/' + filename, import.meta.url));
    if (!response.ok) return;
    const decoded = decodePaintedClues(await response.json(), names);
    if (!decoded?.size) return;
    for (const [family, plates] of decoded) families.set(family, plates);
  } catch {
    return;
  }
  redraw();
}
export function loadPaintedClues(redraw) {
  return loadClueFamilyFile('painted-clues.json', undefined, redraw);
}
export function paintedFamily(surface) {
  return surfaces.get(surface);
}

export function visibleClues(surface, tileID, rotation) {
  return families?.get(surfaces.get(surface))?.get(tileID)?.[rotation];
}
