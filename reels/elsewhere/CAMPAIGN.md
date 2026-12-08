# Elsewhere family campaign

A 30-second vertical edit cut to a 120 BPM score. Every cut lands on a bar, and every interface move lands on a beat or an eighth note. Actor takes from `videos/` alternate with recreated reader pages. The opening, library and closing titles share one center line and punch in on the beat.

- **Footage.** One frosted game card stays in the same place over every take. It shows the room, the spoken line word by word in time with the dialogue, and the composer. When two takes are cut together, the card carries across the cut unchanged. In the solo take, the reader types the lockpick command, sends it from the card, and the reply arrives.
- **Reader pages.** The pages recreate the Night reader with its toolbar, prose, command chevrons and composer. Each command is typed, sent on a beat and flies into the log, and the answer arrives a beat later. The weather demo ends in a montage, one turn per beat, with a sliding room heading, and finishes with the real `+3 points` score toast for turning the vane.
- **Library.** A tilted wall of covers moves in alternating directions with shutter blur. It rushes in, slows while the heading lands word by word, and then speeds up and zooms through into the closer. Each story appears once per column, in the cut's language where that edition exists. Neighboring columns are offset, so no cover sits beside itself.
- **Closer.** "Read together. / Decide together." lands over the laughing take. On the final hit, the footage blurs behind the app icon, the wordmark and the CTA.

Cuts use a zoom whip with radial blur. Footage gets a slow push and a small kick-drum pulse on each bar. `campaign_audio.py` synthesizes the score: an intro, a verse, a drop on the weather demo, a riser over the solo take, a second drop on the library, and a resolving hit on the end card. It adds interface sounds for typing, sending, montage ticks, the score toast and whooshes, and it ducks the music under dialogue. `campaign.json` holds the edit, speech timings in source-take seconds, and the English and German copy.

Render both MP4s on a Mac with Python 3, Pillow, FFmpeg and Lua 5.4 or newer. Set `LUA` if Lua is outside `PATH`.

```sh
python3 reels/elsewhere/campaign.py --out build/videos/elsewhere
```

Use `--locale de-DE` to render one cut. Set `FFMPEG` or pass `--ffmpeg` if the executable is outside `PATH`. Use an empty output directory for another render. With `--stills 11 13.1 15`, the script exports review frames at those times in seconds. Run the tests from this folder with `python3 -m unittest test_campaign`.
