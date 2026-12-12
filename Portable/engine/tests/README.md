# Portable rules verification

Run these commands from a disposable repository checkout with Node 22+ and Swift 6. The smoke fixtures live outside the source tree. No Apple SDK is needed.

```sh
node --test Portable/engine/tests/*.test.mjs
node Portable/engine/tests/trace.mjs Specs/tile_db_new.json 42 2 > /tmp/tundra-match-42.json
swift run -j 2 --package-path Portable/engine/tests/oracle Compare \
  Specs/tile_db_new.json /tmp/tundra-match-42.json
```

The Node suite exercises archived and current catalogs, rotated edges, lake systems, closures, immediate actions, endgame scoring, pack-specific winter camps and replay rejection. The asset tests compare all archived source images byte-for-byte with build output.

The differential executable runs each placement and occupant choice through the original Swift Relux saga. It checks the tile in hand and active seat before every placement, then all scores and reserves after the turn. It also checks final scoring was reached. The generator accepts a numeric seed and 2–5 seats. Pass several trace files to the executable to check several matches. A nonzero status and a `FAIL:` message identify a discrepancy.

A saved match records the game mode and its version, rule-catalog fingerprint, starting seed, players and validated moves. Scoring and deck state are rebuilt from those moves. Keep shipped ruleset versions available or migrate records explicitly when the meaning of an existing move changes. Graphical anchors and skins can change independently of the rules.
