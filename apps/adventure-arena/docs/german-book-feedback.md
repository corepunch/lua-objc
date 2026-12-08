# German edition book feedback

All 13 English originals passed their scripted ending routes before German translation began. Five reviewed German editions are available in the local catalog. All six featured titles have scripted German ending routes.

## German playtests

| Featured edition | Verified in German | Feedback and remaining work |
| --- | --- | --- |
| Das kleine Wetterbüro | Both rain endings by typing and companion choices, all 36 tips and their commands, refusal paths, and 265 side-room choices | In the local German catalog. *Wetterkarte* and *Wetterkiste* now have distinct exact aliases. The side-room tests cover actions and movement, with full side-story playthroughs sampled. [Translation and tests](../zilscript/books-de/pocket-weather/TRANSLATION-STATUS.md) |
| Die letzte Sendung | Solved case in 73 typed steps and 71 numbered selections. Optional tests cover the coastal, monitoring, cable, payroll, listener, maintenance, evidence, return-line and roof-watch investigations | The clock reading and the time a voice was heard now stay distinct. The monitoring walkthrough checks that audible evidence alone leaves the murder-proof flags unset. Other prose and districts still need review. [Translation status](../zilscript/books-de/last-broadcast/TRANSLATION-STATUS.md) |
| Der stille Vektor | Both endings by typing and by numbered choices, eleven hint stages, all 112 annex object choices, and pressure-cut traversal with save/restore | In the local German catalog after a full source review. The terms for the protective switch, core interlock and console now stay distinct across the story, hints and available commands. [Translation and tests](../zilscript/books-de/silent-vector/TRANSLATION-STATUS.md) |
| Der Lehrling des letzten Spielzeugmachers | Both typed endings, the full companion ending, 37 translated hint responses, and six optional repair routes | Character names such as Pip and Nutmeg stay intact. The German text now distinguishes winding the mechanism from damaging it. Additional core dialogue and alternate actions still need review. [Translation status](../zilscript/books-de/wondertown/TRANSLATION-STATUS.md) |
| Die Morde von Limehouse | Both accusation routes by typing and companion choices, the unsuccessful ending, four optional evidence chains, and 63 district object names | In the local German catalog after a full source review. *Eisenhut*, the letter and the account statement form a consistent line of evidence. Reopening the box describes the correct contents after the statement is taken, and the witness box has an exact alias distinct from the statement. [Translation and tests](../zilscript/books-de/limehouse-killings/TRANSLATION-STATUS.md) |
| Das Haus der Ebbe | Both typed and companion endings, 126 optional choices, 63 optional hints, two cork recoveries including save/restore, and the sight-box rehearsal | In the local German catalog after a full source review. Exact aliases now distinguish *Signallinse*, *Signalschild* and *Fensterladen*, including the complete phrase printed on the signal plate. [Translation and tests](../zilscript/books-de/house-of-the-ebb/LOCALIZATION.md) |

Run the localized parser and walkthrough regressions from `zilscript` with `make test-german-walkthroughs`. These tests use scripted inputs.

## Additional German editions and drafts

| Edition | Verified in German | Remaining work |
| --- | --- | --- |
| Die Glocke, die Blätter trug | The main ending by typing and selecting choices, all six district objectives, and selected bread, tapping and practice-leaf paths | German source and cover are in place. The supplemental branches, companion navigation, conditional epilogues and literary review still need a final pass. [Translation status](../zilscript/books-de/bell-grew-leaves/TRANSLATION-STATUS.md) |
| Die Bibliothek der geliehenen Morgen | The shared reading ending by typing and selecting choices, seven hint stages, 303 side-room choices, six district puzzles, both fitting-room solutions, and saving during the delayed reply | In the local German catalog. Closing the cabinet leaves the page retrievable. An interruption cancels the reading-window signal, and restoring a saved signal produces the delayed reply. [Translation and tests](../zilscript/books-de/borrowed-tomorrows/TRANSLATION-STATUS.md) |
| Das Museum der ungesendeten Signale | Both endings by typing and selecting choices, including the lockout after removing and reinserting the spool | The address marks authorize a route, and the audition controls playback. Sending remains locked until both are understood and the spool is played again after reinsertion. Side districts and the cover are still pending. [Translation status](../zilscript/books-de/museum-unsent-signals/TRANSLATION-STATUS.md) |

## Editorial notes for all shipped books

| English title | Proposed German title | Editorial and localization feedback |
| --- | --- | --- |
| The Pocket Weather Bureau | Das kleine Wetterbüro | A gentle entry point with concrete objects and a runaway cloud that gives the reader a reason to experiment. Keep the spoon, ribbon, ladder and weather-card terms aligned with the hints and the actions the parser accepts. |
| The Last Broadcast | Die letzte Sendung | The recorded voice is a hook that works without familiarity with text adventures. Use consistent terms for the recording, chart and clocks so the reader can distinguish audible evidence from a witness account. |
| The Silent Vector | Der stille Vektor | The impossible fifth crew member carries the suspense. Distinguish the breaker, interlock and console in every response, and show a complete usable reset command wherever a hint names it. |
| The Last Toymaker's Apprentice | Der Lehrling des letzten Spielzeugmachers | The toy workshop gives families familiar objects to try. Keep the envelope and the doll's detachable head discoverable through everyday German verbs for opening and fitting. |
| The Limehouse Killings | Die Morde von Limehouse | A locked room and a household of suspects give readers familiar footing. Keep study, lockbox, bank statement and magnifier unambiguous. Recheck access to the document after reopening the box. |
| House of the Ebb | Das Haus der Ebbe | The short format and the relationship with Kit make the tension personal. Preserve the distinction between what changes in the room and what changes in Kit's account, including when revisiting doors, the staircase and the mug. |
| Sanitarium | Das Sanatorium | The abandoned wards establish the atmosphere quickly. Keep the institution's records distinct from the narrator's prose, and verify that lock and container descriptions stay accurate after the reader removes their contents. |
| The Bell That Grew Leaves | Die Glocke, die Blätter trug | The central riddle is easy to picture. Use *Quelle* for the water source and one term for the reed across its dry and wet states. Recheck a blocked ring and a repeated successful ring. |
| The Library of Borrowed Tomorrows | Die Bibliothek der geliehenen Morgen | The lending conceit is the story's strength. Give the last page, the loan and the return distinct names so a reader can reason about who gets tomorrow. Verify that closing the cabinet does not strand a required page. |
| The Museum of Unsent Signals | Das Museum der ungesendeten Signale | One unplayed spool gives the story a focused question. Keep listening, authorizing and sending as different actions. Removing the spool must still invalidate the previous authorization. |
| The Station at Minus One | Der Bahnhof bei minus eins | The delayed train gives the setting its tension. Keep yesterday, the wrong side of midnight and the timetable distinct. Retest upward travel and the named puck, bell and train interactions. |
| The Midnight Ledger | Das Mitternachtsregister | The official paperwork rewards slow deduction. Name the shift register, weight records and hearing consistently, and verify that inspecting a room does not reveal evidence hidden inside a pocket or crate. |
| Blackout at Meridian | Stromausfall in Meridian | The hanging tram gives the reader a clear first priority. Keep the dispatch door and compass route consistent, and verify the wording and outcomes for rescue priorities and character checks. |

The six featured selections cover family reading, classic detection, historical mystery, science-fiction horror and a short supernatural story. The selection is editorial.

## Development titles

| English title | Editorial and localization feedback |
| --- | --- |
| The Water That Answers | The contradiction in the first work order gives the reader a clear lead. Keep the work order, second track and live return distinct. Opening the cover too early now points directly to listening to the tape. |
| The Last Door of Battleworld | Traveling from the village to the Worldship gives the fan adventure a clear escalation. Localize the gate and muster prompts consistently so the reader knows which crossing the current orders authorize. The scripted English route reaches the Worldship. |
