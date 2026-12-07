# Clip Join motion reel

Render the 20-second vertical MP4 and the three numbered promo stills from the repository root.

```sh
make clipjoin-reel
make clipjoin-reel-stills
REEL_SUBFRAMES=1 ./lua-objc reels/clipjoin/init.lua stills /tmp 2.9,6.8,10.3,14.7
```

The storyboard in `views/Reel.etlua` uses the repository’s Reel renderer. `Timeline.lua` supplies the picture and score cues, `Shots.lua` animates the stills and captured controls, and `Score.lua` synthesizes the soundtrack. The three stills show picking clips, tapping Export, and sharing the video. The filter demonstration is an optional beat in the movie.

The four JPEGs in `assets/` come from native iPhone captures of Clip Join with the repository’s demo media. They show the Photos picker, the editor, the Clarendon filter, and the iOS share sheet. Source photographs and attribution are in `References/DemoMedia/`. The text, tap markers, and moving cards are promotional graphics. Each demo video stays paused.

Reel writes the MP4 at 1080 × 1920 and 60 fps with H.264 video and stereo AAC audio. The Make targets write to `build/videos/` by default. Set `OUT` to supply a different movie path or stills directory.

## App Store gallery

The store screenshots are separate from the motion reel. Use six distinct
native captures per device, named `join`, `text`, `stickers`, `filters`, `trim`,
and `format`. Show the named tool with a different example video in each
capture; the text and sticker examples should be real project overlays.
Keep the full tool rows visible. Place captures in `iphone/` and `ipad/` under
one input folder; use PNG or JPEG files.

```sh
python3 reels/clipjoin/gallery.py --full-bleed --locale de-DE \
  --captures /path/to/native/de-DE --out build/store/clipjoin/gallery/de-DE
```

The full-bleed composer overlays only a two-tone title and a soft top scrim
on each screenshot. The editor artwork and controls underneath are native app
captures, not mockups. Localized headlines are shared with the App Preview in
`store-captions.json`; typefaces with real Cyrillic and CJK glyphs are selected
per locale. The composer creates ordered App Store JPEGs, a contact sheet, and
`gallery.json` with the exact captions, dimensions, and capture checksums.
See [the native fixture](../../test/clipjoin-gallery/README.md) to capture using
the same launch-scoped locale as the actual app.
The iPhone and iPad sets are 1320 × 2868 and 2048 × 2732 respectively.
`--family` and `--slot` support partial runs for QA, not release.

Run `PYTHONDONTWRITEBYTECODE=1 python3 reels/clipjoin/test_gallery.py` to
check both output dimensions, render bounds and duplicate-capture handling.
Check the contact sheet separately to confirm the example footage, not just
the editor panel and backdrop color, differs between slots.

## Localized store release

`store-captions.json` is the single source for the six two-line headlines
across the screenshot and preview renderers. `store-metadata.json` holds
localized listing copy for the same ten App Store Connect locales.

- [Native still capture](../../test/clipjoin-gallery/README.md) records the
  actual localized Clip Join UI on iPhone and iPad and validates each gallery.
  The store preset is `--full-bleed --locale <ASC locale>`: the native capture
  reaches every edge, with the caption laid over the top and real editor controls
  visible below. Trim uses sunset footage, not the old dog scene.
- [Native preview capture](../../test/clipjoin-preview/README.md) records six
  actual playing editor scenes per language. `preview.py` applies the same
  headline styling and produces a verified 24-second iPhone App Preview at
  886 × 1920, H.264 at 30 fps plus AAC. Specify the generated poster timecode;
  it points to the first feature title over app footage.
- `publish_media.py` validates the inputs locally by default. With `--apply`,
  it only changes the selected editable version's draft placements. Use
  `--stage-preview` to queue a fresh movie separately from transcoding and
  `--verify` to confirm checksums, order, delivery states and poster. Do not
  submit until the signed build and all ten localized screenshot and preview
  groups have been read back. No README command automatically submits for review.
