# Elsewhere family campaign

The vertical edit uses shared actor takes from `videos/` and full-screen story pages between them. The story pages recreate the Night reader in San Francisco, with typed prose, command chevrons and the bottom composer. Bell Court leads into the full prophecy take. The Weather Bureau sequence scrolls through several turns, and the solo scene shows the window puzzle from The Limehouse Killings. Library covers from both release catalogs move through one continuous three-column shelf beneath a fixed heading. New covers enter one at a time along the bottom edge. The opening and laughing closer both use full-bleed footage with centered titles. `campaign.json` holds the edit and the English and German copy. Both cuts use the dialogue and room sound from the takes, plus the score and localized on-screen text.

Render both MP4s on a Mac with Python 3, Pillow, FFmpeg and Lua 5.4 or newer. Set `LUA` if Lua is outside `PATH`.

```sh
python3 reels/elsewhere/campaign.py --out build/videos/elsewhere
```

Use `--locale de-DE` to render one cut. Set `FFMPEG` or pass `--ffmpeg` if the executable is outside `PATH`. Use an empty output directory for another render. With `--stills 11 13.1 15`, the script exports review frames at those times in seconds.
