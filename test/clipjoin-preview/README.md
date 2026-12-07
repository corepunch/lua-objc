# Native Clip Join App Store preview

The private fixture imports six licensed sample clips, uses the production
preview player and editing actions, and never opens Photos or the iOS share
sheet. It is not included in the shipping app. See the sibling clipjoin-gallery
README for the sample footage sources and attribution.

Prepare an overlay with this directory's Lua files under test/clipjoin-preview/
and the gallery's six media files under GalleryMedia/. Build and install on an
existing iPhone simulator:

```sh
make -f scripts/ipad/build.mk SDK=iphonesimulator APP=clipjoin \
  APP_BUNDLE=clipjoin-native-preview BUNDLE_ID=org.luaobjc.clipjoin.nativepreview \
  APP_ENTRY=test/clipjoin-preview/init.lua OVERLAY="$OVERLAY" app
xcrun simctl install "$DEVICE" build/ipad/iphonesimulator-arm64/clipjoin-native-preview.app
bash test/clipjoin-preview/capture.sh "$DEVICE" org.luaobjc.clipjoin.nativepreview "$CAPTURES"
python3 reels/clipjoin/preview.py --captures "$CAPTURES" --out "$OUT"
```

Reserve the simulator for this recording so other test apps cannot appear in the
movie. Each native take starts the actual player only after the selected edit is
ready. The renderer uses Pillow, FFmpeg and the shared store captions and fonts.
It writes a portrait H.264/AAC master and a checksum manifest for every selected
locale, and verifies a complete video decode before promoting the file.
