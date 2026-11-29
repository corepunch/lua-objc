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
| `infocom.lurkinghorror` | 71 | 0 | 181 | 45 |
| `books.blackout-at-meridian` | 70 | 0 | 134 | 7 |
| `books.blackwood-horror` | 32 | 0 | 143 | 31 |
| `books.last-door-of-battleworld` | 32 | 1 | 54 | 5 |
| `books.last-broadcast` | 14 | 0 | 67 | 10 |
| `books.silent-vector` | 14 | 0 | 48 | 5 |
| `books.pocket-weather` | 12 | 0 | 54 | 6 |
| `books.wondertown` | 12 | 0 | 92 | 22 |
| `books.limehouse-killings` | 11 | 0 | 96 | 17 |
| `books.house-of-the-ebb` | 7 | 0 | 21 | 0 |
| `books.the-midnight-ledger` | 7 | 0 | 32 | 0 |
| `books.bell-grew-leaves` | 4 | 0 | 14 | 1 |
| `books.borrowed-tomorrows` | 4 | 0 | 12 | 1 |
| `books.museum-unsent-signals` | 4 | 0 | 17 | 1 |
| `books.station-minus-one` | 4 | 0 | 24 | 1 |
| `books.the-water-that-answers` | 2 | 1 | 7 | 0 |
