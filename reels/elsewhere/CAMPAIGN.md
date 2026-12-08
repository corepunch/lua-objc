# Elsewhere family campaign

A 30-second vertical edit cut to a 120 BPM score. Cuts land on beats, and major interface changes can use eighth notes. Actor takes from `videos/` alternate with recreated reader pages. The opening, library and closing titles share one center line. The first second lets the scene settle before dialogue. Both versions use the same English audio with localized on-screen text.

- **Footage.** Bold white game text sits directly over the footage, with a soft dark stroke for legibility. Story lines appear word by word. The family's discussion stays in the original audio, and the story text carries across their cut. The five-second solo take shows two turns from The Limehouse Killings, opening the study window with lockpicks and moving southwest into the garden.
- **Reader pages.** The pages recreate the Night reader with its toolbar, prose, command chevrons and composer. The hallway transcript stays open as the command slides into the log and the story continues underneath it. The three-second weather demo shows the weather card command, its result and the move west into the kitchen. The edit uses the whole family take after the prophecy, with the on-screen line fading as the laughter begins.
- **Library.** A three-second tilted wall of covers moves in alternating directions with shutter blur. It rushes in, slows while the heading lands word by word, and then speeds up and zooms through into the closer. Each story appears once per column, in the cut's language where that edition exists. Neighboring columns are offset, so no cover sits beside itself.
- **Closer.** "Read together. / Decide together." lands over the laughing take. On the final hit, the footage blurs behind the app icon, the wordmark and the CTA.

Cuts between footage and the full-screen reader spend 0.6 seconds shifting focus. The outgoing shot pushes in and defocuses, the images dissolve at peak blur, and the incoming shot settles into focus. Other cuts use a zoom whip with radial blur. Footage gets a slow push and a small kick-drum pulse on each bar. `campaign_audio.py` synthesizes the score: an intro, a verse, a drop on the weather demo, a riser over the solo take, a second drop on the library, and a resolving hit on the end card. It adds sounds for typing, sending, replies and cuts. The score ducks under dialogue. `campaign.json` holds the edit, speech timings in source-take seconds, and the English and German copy.

Render both MP4s on a Mac with Python 3, Pillow, FFmpeg and Lua 5.4 or newer. Set `LUA` if Lua is outside `PATH`.

```sh
python3 reels/elsewhere/campaign.py --out build/videos/elsewhere
```

Use `--locale de-DE` to render one cut. Set `FFMPEG` or pass `--ffmpeg` if the executable is outside `PATH`. Use an empty output directory for another render. With `--stills 11 13.1 15`, the script exports review frames at those times in seconds. Run the tests from this folder with `python3 -m unittest test_campaign`.

The 1080 × 1920 masters are ready for Shorts. Use the same masters to export the 886 × 1920 iPhone App Previews. The center crop leaves room for the localized titles, and the final horizontal scale fills the frame.

```sh
preview_dir=build/videos/elsewhere/app-store
mkdir -p "$preview_dir"
for locale in en-US de-DE; do
  "${FFMPEG:-ffmpeg}" -n -i "build/videos/elsewhere/Elsewhere-Family-Campaign-$locale.mp4" \
    -vf 'crop=1000:1920:40:0,scale=886:1920:flags=lanczos,setsar=1' \
    -c:v libx264 -preset fast -profile:v high -level:v 4.0 -pix_fmt yuv420p \
    -b:v 11M -maxrate 12M -bufsize 18M \
    -color_primaries bt709 -color_trc bt709 -colorspace bt709 \
    -c:a aac -b:a 256k -ac 2 -ar 48000 -movflags +faststart \
    "$preview_dir/Elsewhere-App-Preview-$locale.mp4"
done
```

In App Store Connect, choose the poster at `00:00:00:27` (30 fps). The opening title is visible by that frame.
