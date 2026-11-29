# Adventure sizes

21 games with a `game.json` manifest under `books/` or `infocom/`.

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
| `books.station-minus-one` | 78 | 0 | 102 | 2 |
| `books.limehouse-killings` | 74 | 0 | 159 | 22 |
| `books.the-water-that-answers` | 74 | 1 | 79 | 4 |
| `books.blackwood-horror` | 72 | 0 | 183 | 35 |
| `books.pocket-weather` | 72 | 0 | 115 | 6 |
| `books.wondertown` | 72 | 0 | 154 | 22 |
| `infocom.lurkinghorror` | 71 | 0 | 181 | 45 |
| `books.bell-grew-leaves` | 70 | 0 | 80 | 1 |
| `books.blackout-at-meridian` | 70 | 0 | 132 | 7 |
| `books.borrowed-tomorrows` | 70 | 0 | 78 | 3 |
| `books.house-of-the-ebb` | 70 | 0 | 84 | 1 |
| `books.last-broadcast` | 70 | 0 | 124 | 10 |
| `books.last-door-of-battleworld` | 70 | 1 | 95 | 8 |
| `books.museum-unsent-signals` | 70 | 0 | 83 | 3 |
| `books.silent-vector` | 70 | 0 | 104 | 5 |
| `books.the-midnight-ledger` | 70 | 0 | 96 | 1 |
