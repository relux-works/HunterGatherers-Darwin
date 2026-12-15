# Seasonal artwork for New Horizons

Amber Valley (`summer`), Red Ochre (`ochre`), First Snow (`snow`) and Polar Night (`aurora`) are optional artwork for the 97-tile New Horizons catalog. A local or online player can choose them in Tundra Clans or HG Classic. Each mode remembers its own choice on that device. A fresh installation uses the northern paintings in Tundra Clans and Woodcut in HG Classic. The 95-tile Ancient Trails catalog keeps First Light and Trail Map.

## Rendering

The canonical 547 files live in `Portable/atelier/`. The web build publishes them at `atelier/` beneath its own root, preserving names and SVG bytes. Android can read the same generated assets. Apple can package the same canonical source tree. The additional `Portable/atelier-clues.json` is published separately as `data/atelier-clues.json` and uses the existing 256-unit painted-clue rectangle format. The supplied SVG scoring layers already contain every animal, fish and special mark. Wildlife and mark samples are for the field guide.

Draw the actual 400-unit square from `<scheme>/<tile ID>.svg` at the tile’s quarter-turn rotation. For an awarded winter camp in First Snow or Polar Night, draw `overlays/winter-camp.svg` once over the painted square. The warm series use the ordinary camp indicator. On the board, locate a figure through `anchors.json`, looking up the original tile ID and the original `connection_id` in its `features` list. For each clockwise quarter turn rotate its normalised center from `(x,y)` to `(1-y,x)`. Use the actual painted square, including its board inset. Draw the figure upright, centered there, with an edge length equal to the original `size` times the painted tile edge. The supplied size ranges from 0.20 to 0.34.

Token names are `tokens/<scheme>-<role>-<colour>.svg`. The real roles are `hunter`, `gatherer`, `fisher` and `hut`. The seat order is yellow, red, green, blue and violet. Interactive round buttons have their own comfortable hit area and localized role names. Their centers may move nearby to keep another control or a scoring symbol visible. Their leader always identifies the original legal site. Choosing an appearance never submits a move, exchanges a seat, changes a winter award or writes the game record.

## Verification

Run `node scripts/atelier-clues.mjs --check` from `Portable/` with the pinned Playwright Chromium installed. To regenerate after an authorized artwork change, use `--write`. The generator rasterizes each authored scoring group independently with the SVG's original definitions and transforms, then rounds the ink envelope outwards to the shared grid.

The portable renderer keeps an 8-megapixel shared decoded-image cache. Visible seasonal plates use at most 5 megapixels, leaving capacity for figures, the hand and winter frames. An existing surface from the same vector remains visible while the next appropriate zoom tier decodes. Run `TUNDRA_TEST_DIST="$(pwd -P)/../.temp/portable-dist" node --test scripts/atelier.test.mjs` from `Portable/` after `npm run build` to exercise exact source identity, all four seasonal rotations, historical settings, a mixed table and the large high-density cache boundary.

Each season has one checked-in WebP overview under `Portable/atelier-previews/`. It holds 97 unrotated original paintings in sorted tile-ID order, laid out across ten columns of 48×48px cells. The final three cells are unused. The board can fit a complete family from that one image while the individual vectors decode. The overview counts toward the existing 8-megapixel shared image cache. A close hand is prioritized at its real display resolution. During a delayed switch, the visible board retains one coherent look and remains interactive. A genuine missing individual painting retains the original fallback.

Run `node scripts/atelier-previews.mjs --check` from `Portable/` with the pinned Playwright Chromium installed to compare the four overviews with all 388 unmodified sources. Use `--write` after an authorized artwork change. The normal build copies the canonical WebP files byte for byte.
