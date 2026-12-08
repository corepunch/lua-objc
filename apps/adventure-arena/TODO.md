# Elsewhere German release TODO

## Local catalog

Five of the 13 originals are available in the German catalog. Each has a German cover, uses `books-de` and `zork-de`, and has scripted German playtests.

| Book | What was verified |
| --- | --- |
| Das kleine Wetterbüro | Both rain endings through typed commands and companion choices, all 36 tips and their commands, refusal states, and 265 side-room choices. |
| Der stille Vektor | Both endings through typed commands and companion choices, eleven hint stages, annex object choices, and pressure-lock crossing, reversal, and save/restore. |
| Die Morde von Limehouse | Both accusation endings through typed commands and companion choices, the unsuccessful ending, four optional evidence chains, and 63 district object names. |
| Das Haus der Ebbe | Both endings through typed commands and companion choices, 126 optional choices, 63 optional hints, cork recovery and save/restore, and the sight-box rehearsal. |
| Die Bibliothek der geliehenen Morgen | The shared reading ending through typed commands and companion choices, seven hint stages, six district puzzles, 303 side-room choices, both fitting-room solutions, and saving during the delayed reply. |

See the [per-book feedback](docs/german-book-feedback.md) for all 13 originals. Four of these five are featured. The remaining featured titles are *Die letzte Sendung* and *Der Lehrling des letzten Spielzeugmachers*.

## German drafts to finish

- [ ] **Die letzte Sendung** (`last-broadcast`, featured slot 2). The case solves in 73 typed steps and 71 numbered selections. Thirteen German tests pass, including the coast, monitoring, cable, payroll, listener, maintenance, evidence, return line, roof watch, and shore crew. Finish the storm store, sorting bay, drain and net arch with its portable crossplate, the relief parcel and family-name route from the felt passage to the boat room, and the teacup scene. Review the remaining machine-drafted core and alternate responses against the English clues. Finish the German object names, hidden companion commands, and tests for those routes and their epilogues.
- [ ] **Der Lehrling des letzten Spielzeugmachers** (`wondertown`, featured slot 4). Both typed endings, the full companion ending, the hints, 60 optional rooms, and the six repair and counterweight routes have been exercised. Finish line-by-line review of the remaining workshop fixtures, secondary town, den and study props, Tolliver notes, heart and key mechanisms, and alternate gift and ending responses. Recheck full displayed object names, timed dawn, and save/restore. See the [book status and outstanding source routines](zilscript/books-de/wondertown/TRANSLATION-STATUS.md).
- [ ] **Die Glocke, die Blätter trug** (`bell-grew-leaves`). The manuscript, cover, and authored choices are in German. Twelve tests pass, and the vocabulary lint has no critical findings. Independently review prose against the original. Finish supplementary companion navigation, full displayed-name checks, alternate bread, tapping and practice-leaf states, the conditional epilogues, and save/restore. Run a complete numbered route and add the German catalog metadata after verification.
- [ ] **Das Museum der ungesendeten Signale** (`museum-unsent-signals`). The four main rooms, instructions, and both endings are translated and tested with typed commands and companion choices. The two sending keys stay locked after lifting and reinserting the spool until it is played again. Side-room and object names have a first German pass. Translate their prose, route blocks, choices and hidden commands, the Mira and loan custody scenes, the transfer run, and the optional epilogues. Verify the side-district routes against the English tests and add the German cover.

## German editions still to start

- [ ] **Das Sanatorium** (`blackwood-horror`). Translate the narrative, case and patient records, vocabulary, and companion choices. Check the lock and container branches after taking their contents.
- [ ] **Der Bahnhof bei minus eins** (`station-minus-one`). Keep the timetable, yesterday, and the wrong side of midnight distinct. Exercise lifts and stairs, the named puck, the bell, and train interactions.
- [ ] **Das Mitternachtsregister** (`the-midnight-ledger`). Keep the shift register, weight records, and hearing terminology consistent. Verify that concealed evidence stays undisclosed until the pocket or crate is examined appropriately.
- [ ] **Stromausfall in Meridian** (`blackout-at-meridian`). Translate the rescue and routing decisions and the character check vocabulary. Test the hanging tram, dispatch door, compass route, and the separate rescue priorities.

## Release verification and App Store Connect

- [ ] Finish and playtest all 13 German originals. Register each reviewed edition and confirm the app offers only German books when its language is German. Verify the six featured titles and their order in both languages.
- [ ] Run the German and English book suites, the app localization and packaging tests, and smoke-test the final installed build in both languages on the supported device sizes. The wider repository suite currently fails its existing tracked-workspace size check.
- [ ] Use the repository Makefiles and the `asc` Keychain profile `corepunch` for the staged EN/DE version. Apply the [storefront copy](docs/store-localization.md), create the `de-DE` localization, and attach the verified final build.
- [ ] Capture English and German screenshots and App Previews from the final localized app UI for each supported device set. Inspect text, captions, overlap, and readability. Upload to the editable App Store Connect version and verify what appears for each locale and device. Identify any fallback media.
- [ ] Share the direct editable version link, the uploaded media list, and playable previews or screenshot contact sheets. Ask explicitly whether the uploaded media is approved and whether to submit that exact version to Apple. Keep it editable pending approval, and ask again if the media changes.

The only verified App Store Connect version is the existing 1.0.0. This release work has made no App Store Connect changes.
