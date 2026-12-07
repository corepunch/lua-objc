# Clip Join native store capture fixture

Build an iPhone/iPad simulator app with entry `test/clipjoin-gallery/init.lua` and
the real `apps/clipjoin` sources. Provide the six portrait input clips under
`Workspace/GalleryMedia/` in the fixture (never in the shipping app). The
waterfall, forest, mountains and coast clips are from `References/DemoMedia`.
The gallery launch script sets the scene and captures to the app data container.

The trim demo uses a [golden-hour field photograph](https://images.unsplash.com/photo-1470252649378-9c29740c9fa8)
and the format demo uses Kevin Young’s [city skyline](https://unsplash.com/photos/-icmOdYWXuQ),
both under the [Unsplash license](https://unsplash.com/license). Download the
1080 × 1920 gallery crops and turn them into short motion clips:

```sh
curl -fL 'https://images.unsplash.com/photo-1470252649378-9c29740c9fa8?fit=crop&w=1080&h=1920&q=90' -o /tmp/clipjoin-sunrise.jpg
curl -fL https://picsum.photos/id/1067/1080/1920 -o /tmp/clipjoin-city.jpg
swiftc test/clipjoin-gallery/make-sample.swift -o /tmp/clipjoin-make-sample
/tmp/clipjoin-make-sample /tmp/clipjoin-sunrise.jpg /tmp/sunrise.mp4
/tmp/clipjoin-make-sample /tmp/clipjoin-city.jpg /tmp/sample-b.mp4
```

Prepare an overlay directory with `test/clipjoin-gallery/*.lua` at that same
relative path and all six MP4s in `GalleryMedia/`. Then build, install on an
existing booted simulator, and capture all six native screens:

```sh
make -f scripts/ipad/build.mk SDK=iphonesimulator APP=clipjoin \
  APP_BUNDLE=clipjoin-gallery BUNDLE_ID=org.luaobjc.clipjoin.gallery \
  APP_ENTRY=test/clipjoin-gallery/init.lua OVERLAY="$OVERLAY" app
xcrun simctl install "$DEVICE" build/ipad/iphonesimulator-arm64/clipjoin-gallery.app
bash test/clipjoin-gallery/capture.sh "$DEVICE" org.luaobjc.clipjoin.gallery "$CAPTURES/iphone"
```

Repeat on iPad into `$CAPTURES/ipad`, then use `reels/clipjoin/gallery.py`
with `--full-bleed` to overlay short headlines on the native editor with no marketing
frame. Validate the output JPEGs for both Apple device sets.

For a native localized batch, run:

```sh
bash test/clipjoin-gallery/localized.sh "$DEVICE" org.luaobjc.clipjoin.gallery \
  iphone "$OUTPUT" de-DE fr-FR
```

Use `ipad` on an existing iPad simulator, and omit the locale arguments to
build all ten languages. The fixture uses launch-scoped Apple language/region
preferences (not the simulator's global settings) and fails on an editor-locale
mismatch. Output groups use App Store locale identifiers. The render and video
workflows share the two-line captions in `reels/clipjoin/store-captions.json`.
