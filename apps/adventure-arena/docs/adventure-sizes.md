# Adventure sizes

22 games with a `game.json` manifest under `books/` or `infocom/`.

From the lua-objc root, run `lua apps/adventure-arena/tools/adventure-sizes.lua` to regenerate this report.

The script follows each manifest's entry point and its package-local literal ZIL imports.
It counts unique top-level room and object IDs. Setup-only rooms have their own column.
Objects include scenery, characters, and package-local globals. Takeables are objects with
`TAKEBIT`, including starting gear and alternate item states. These source counts measure
authored content. Reachability, puzzle count, ending count, and playtime require separate analysis.

| Game ID | Authored rooms | Setup rooms | Object IDs | Takeable IDs |
| --- | ---: | ---: | ---: | ---: |
| `infocom.zork1` | 110 | 0 | 122 | 60 |
| `infocom.planetfall` | 105 | 0 | 150 | 44 |
| `infocom.zork3` | 89 | 0 | 139 | 24 |
| `infocom.zork2` | 86 | 0 | 165 | 51 |
| `infocom.spellbreaker` | 79 | 0 | 169 | 61 |
| `infocom.lurkinghorror` | 71 | 0 | 181 | 45 |
| `books.blackout-at-meridian` | 27 | 0 | 78 | 10 |
| `books.station-minus-one` | 27 | 0 | 57 | 4 |
| `books.last-door-of-battleworld` | 25 | 1 | 45 | 3 |
| `books.blackwood-horror` | 23 | 0 | 121 | 29 |
| `books.last-broadcast` | 20 | 0 | 80 | 12 |
| `books.night-signal` | 20 | 0 | 23 | 11 |
| `books.pocket-weather` | 20 | 0 | 66 | 6 |
| `books.wondertown` | 20 | 0 | 102 | 22 |
| `books.borrowed-tomorrows` | 19 | 0 | 33 | 6 |
| `books.the-water-that-answers` | 19 | 1 | 24 | 2 |
| `books.bell-grew-leaves` | 17 | 0 | 39 | 6 |
| `books.museum-unsent-signals` | 16 | 0 | 32 | 2 |
| `books.silent-vector` | 14 | 0 | 49 | 5 |
| `books.house-of-the-ebb` | 12 | 0 | 29 | 1 |
| `books.limehouse-killings` | 12 | 0 | 97 | 17 |
| `books.the-midnight-ledger` | 7 | 0 | 32 | 0 |
