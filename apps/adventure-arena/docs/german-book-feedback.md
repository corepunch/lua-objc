# German edition book feedback

All 13 English originals passed their scripted ending routes before German translation began. German drafts now exist for the six featured titles. Each has a scripted German ending route, and the remaining seven originals still need German editions.

## German playtests

| Featured edition | Verified in German | Feedback and remaining work |
| --- | --- | --- |
| Das kleine Wetterbüro | Both rain endings, three hint levels, and refusal paths for incomplete work | Lead with ordinary objects and keep instructions consistent. The two words *Wetterkarte* and *Wetterkiste* needed distinct exact aliases. [Translation status](../zilscript/books-de/pocket-weather/TRANSLATION-STATUS.md) |
| Die letzte Sendung | Solved case in 73 typed steps, including the recordings, witness statements, and reconstruction | The translated case should keep the time on a clock distinct from the time a voice was heard. Alternate districts and companion actions still need review. [Translation status](../zilscript/books-de/last-broadcast/TRANSLATION-STATUS.md) |
| Der stille Vektor | Both endings by typing and by numbered choices, eleven hint stages, all 112 annex object choices, and pressure-cut traversal with save/restore | In the local German catalog after a full source review. The terms for the protective switch, core interlock and console now stay distinct across the story, hints and available commands. [Translation and tests](../zilscript/books-de/silent-vector/TRANSLATION-STATUS.md) |
| Der Lehrling des letzten Spielzeugmachers | Full and partial endings, including the unoiled ladder and the refusal to finish early | Keep character names such as Pip and Nutmeg intact. The literal draft changed a winding instruction into an injury. Optional narration and choices need the same review as the main path. [Translation status](../zilscript/books-de/wondertown/TRANSLATION-STATUS.md) |
| Die Morde von Limehouse | Both accusation routes in 61 commands each, Nell's private interview, and the optional ferry investigation | *Eisenhut*, the letter and the account statement now form a consistent line of evidence. Exact aliases distinguish the plants, their labels and the potting bench. Other side districts still need prose and vocabulary review. [Translation status](../zilscript/books-de/limehouse-killings/TRANSLATION-STATUS.md) |
| Das Haus der Ebbe | Both typed and companion endings, 126 optional choices, 63 optional hints, two cork recoveries including save/restore, and the sight-box rehearsal | In the local German catalog after a full source review. Exact aliases now distinguish *Signallinse*, *Signalschild* and *Fensterladen*, including the complete phrase printed on the signal plate. [Translation and tests](../zilscript/books-de/house-of-the-ebb/LOCALIZATION.md) |

Run the localized parser and walkthrough regressions from `zilscript` with `make test-german-walkthroughs`. These tests use scripted inputs.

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
