# Keeping role pieces clear of the artwork

The Apple board reads `painted-clues.json` from its application bundle. It describes small regions of the unrotated illustrations that carry game information. The local and shared boards rotate and scale these regions with the tile. Visible role choices retain their existing touch targets and spacing. When the original position would cover a clue, the board favors a clear nearby position and draws a leader back to the same legal site. Settled pieces use the same resource. All coordinates in the game record continue to refer to the original connection.

The resource contains four sets of envelopes.

- **Northern paintings** use the pixel difference between two renders of the same tile with its original terrain and random seed. Removing the animals, counts, standing stones and special symbol reveals their visible shapes.
- **Living Ink and Woodcut** share the authored vector object geometry. Woodcut's three raster levels are generated from these SVGs.
- **Scout Marks** uses the actual transformed groups in its own diagrams.
- **First Light** uses the individual glyphs from the original 95-piece catalog's paintings. The generator verifies their anchors against `Specs/first_light_anchors.json`. The procedural Trail Map keeps its terrain anchors.

The offline generator rounds each envelope outward to a 256-unit grid. The app decodes the compact resource once. During play it uses the visible tiles' boxes, without sampling or decoding artwork to arrange a marker.

## Regenerate and verify

With the project's Node.js development dependencies and pinned Playwright Chromium installed in `Portable/`, run these commands from the repository root.

```sh
node .scripts/apple/painted-clues.mjs
node .scripts/apple/painted-clues.mjs --check
python3 .scripts/apple/test-optimized.py
```

The authoring command writes `HunterGatherers-iOS/App/Assets/painted-clues.json`. Check mode compares the newly calculated bytes with that file. The ordinary Apple unit suite exercises artwork selection, rotations, older catalog geometry, dense sites and the settled pieces. The local and shared window suites check live accessibility names, and the shared southern placement checks the deer's visible footprint. Optimized builds compare the actual bundled resource against its source on both macOS and iPhoneOS. Their `resources` result includes `paintedClueBytes` and `paintedClueSHA256`.
