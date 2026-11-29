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
| `books.blackout-at-meridian` | 111 | 0 | 194 | 14 |
| `infocom.zork1` | 110 | 0 | 122 | 60 |
| `books.station-minus-one` | 109 | 0 | 152 | 10 |
| `books.pocket-weather` | 107 | 0 | 168 | 10 |
| `books.last-broadcast` | 106 | 0 | 178 | 17 |
| `infocom.planetfall` | 105 | 0 | 150 | 44 |
| `infocom.zork3` | 89 | 0 | 139 | 24 |
| `infocom.zork2` | 86 | 0 | 165 | 51 |
| `books.bell-grew-leaves` | 84 | 0 | 103 | 6 |
| `books.limehouse-killings` | 82 | 0 | 169 | 22 |
| `books.the-water-that-answers` | 81 | 1 | 87 | 5 |
| `books.house-of-the-ebb` | 80 | 0 | 98 | 2 |
| `books.museum-unsent-signals` | 80 | 0 | 99 | 5 |
| `books.blackwood-horror` | 79 | 0 | 191 | 36 |
| `books.borrowed-tomorrows` | 79 | 0 | 96 | 7 |
| `books.wondertown` | 79 | 0 | 163 | 23 |
| `infocom.spellbreaker` | 79 | 0 | 169 | 61 |
| `books.silent-vector` | 78 | 0 | 115 | 5 |
| `books.last-door-of-battleworld` | 76 | 1 | 106 | 10 |
| `books.the-midnight-ledger` | 76 | 0 | 105 | 2 |
| `infocom.lurkinghorror` | 71 | 0 | 181 | 45 |
