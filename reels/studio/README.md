# Luapp App Store media

The [original Studio reel](../promo/README.md) shows a working app, a source change, and a 3D game. This App Store edit follows the same progression with footage captured in the current Luapp interface on each device.

The capture fixture in [test/studio-gallery](../../test/studio-gallery) uses the production controller, bundled Habit Tracker, Platformer and Racing templates, and native inputs. The recording demonstrates the prompt editor without sending the draft to an AI provider. The visible title edit exercises the app's normal save-and-run path. The fixture is separate from the Store package.

```sh
mkdir -p build/luapp-gallery-overlay/test/studio-gallery
cp test/studio-gallery/{init,Controller}.lua build/luapp-gallery-overlay/test/studio-gallery/
make -f scripts/ipad/build.mk SDK=iphonesimulator APP=studio \
  APP_BUNDLE=LuappGallery BUNDLE_ID=org.luaobjc.studio.luappgallery \
  APP_ENTRY=test/studio-gallery/init.lua OVERLAY=build/luapp-gallery-overlay app
xcrun simctl install "$DEVICE" build/ipad/iphonesimulator-arm64/LuappGallery.app
python3 test/studio-gallery/capture.py --device "$DEVICE" \
  --app org.luaobjc.studio.luappgallery --family iphone --out build/luapp-native
python3 reels/studio/store_media.py --captures build/luapp-native --out build/luapp-store-media
```

Capture the iPad with `--family ipad --codec hevc`. Use a 13-inch iPad simulator for the large-display gallery. Workspace stills use landscape bounds. The template sheet uses the simulator's native bounds so its real modal is visible. The preview renderer expects portrait recordings on both devices. The capture command also supports `--only stills`, `--only video` and repeated `--shot` options.

The render requires Pillow and FFmpeg. Use `--ffmpeg` to specify its path. It writes one 24-second H.264 App Preview per device, a suggested poster, eight ordered screenshots, a contact sheet, and checksum manifests. Run `python3 -m unittest discover -s reels/studio` for the gallery and caption checks.

For the App Store, use the standard media row with one preview followed by Habit Tracker and Platformer. Show Racing, the AI assistant, stats, the editor, templates, and the project library further along the product page. Leave the separate Search Results creative asset empty so the default media can appear there. Use App Store Connect's Preview view to check how Apple lays out search and product-page assets for each device.

## Luapp motion film

The 29-second portrait promo leads with building and running native apps and games on iPhone. In the tracker scene, a lighter chat sheet opens over the running app and closes after the highlighted rename. The full-screen app then shows a tested switch. During gameplay the sheet opens over the platformer, stays open across the cut to the racer, and slides away for the final race. The game footage shows separately captured native runs before and after the fixture's source edits. The end card mentions built-in Git and GitHub support.

Build and install the capture app as above with a second overlay for the two game stage templates.

```sh
motion_overlay=build/luapp-motion-overlay
for game in Platformer Racing; do
  stage="apps/studio/Documents/Games/$game/views/pages/Stage.etlua"
  mkdir -p "$motion_overlay/${stage%/*}"
  sed 's/ virtualGamepad="true"//' "$stage" > "$motion_overlay/$stage"
done
make -f scripts/ipad/build.mk SDK=iphonesimulator APP=studio \
  APP_BUNDLE=LuappGallery BUNDLE_ID=org.luaobjc.studio.luappgallery \
  APP_ENTRY=test/studio-gallery/init.lua \
  OVERLAY="build/luapp-gallery-overlay $motion_overlay" app
xcrun simctl install "$DEVICE" build/ipad/iphonesimulator-arm64/LuappGallery.app
python3 test/studio-gallery/capture.py --device "$DEVICE" \
  --app org.luaobjc.studio.luappgallery --family iphone --out build/luapp-native \
  --shot habit --shot platformer --shot racing --shot stats --shot source \
  --shot chat-full-reply --shot chat-full-tested --shot chat-followup
python3 test/studio-gallery/capture.py --device "$DEVICE" \
  --app org.luaobjc.studio.luappgallery --family iphone --out build/luapp-motion-takes --motion-games
```

Align the trim points on the same gameplay beat in the original and revised takes.

```sh
mkdir -p build/luapp-motion/{platformer,platformer-edited,racing,racing-edited,stills}
for take in platformer platformer-edited; do
  ffmpeg -ss 0.35 -i "build/luapp-motion-takes/iphone/preview-$take-take.mov" \
    -vf 'fps=30,scale=900:1956' \
    -frames:v 108 -q:v 3 "build/luapp-motion/$take/%03d.jpg"
done
for take in racing racing-edited; do
  ffmpeg -ss 4.04 -i "build/luapp-motion-takes/iphone/preview-$take-take.mov" \
    -vf 'trim=duration=1.62,setpts=2.25*(PTS-STARTPTS),fps=30,scale=900:1956,tpad=stop_mode=clone:stop_duration=0.15' \
    -frames:v 108 -q:v 3 "build/luapp-motion/$take/%03d.jpg"
done
ffmpeg -i build/luapp-native/iphone/habit.png -vf 'crop=1320:1548:0:1320,gblur=sigma=45,scale=402:472' \
  -frames:v 1 build/luapp-motion/habit-chat-backdrop.png
./lua-objc reels/studio/motion.lua render build/luapp-motion/Luapp-Edit-and-Run-on-iPhone.mp4
./lua-objc reels/studio/motion.lua clip build/luapp-motion/Luapp-Rename-Before-Chat-Closes.mp4 3.2 9.7
LUAPP_RENAME_AFTER_CLOSE=1 ./lua-objc reels/studio/motion.lua clip build/luapp-motion/Luapp-Rename-After-Chat.mp4 3.2 9.7
```

### iPhone App Preview

The store cut uses native iPhone recordings of the same story. It keeps the tracker rename before the chat closes and changes the platformer sky while the water stays blue. Use the same capture fixture with the gamepads hidden.

```sh
python3 test/studio-gallery/capture.py --device "$DEVICE" \
  --app org.luaobjc.studio.luappgallery --family iphone --out build/luapp-motion-takes --store-tracker
python3 test/studio-gallery/capture.py --device "$DEVICE" \
  --app org.luaobjc.studio.luappgallery --family iphone --out build/luapp-motion-takes --store-games
python3 test/studio-gallery/capture.py --device "$DEVICE" \
  --app org.luaobjc.studio.luappgallery --family iphone --out build/luapp-native --shot platformer-cover
python3 reels/studio/store_media.py --story-takes build/luapp-motion-takes/iphone \
  --soundtrack build/luapp-motion/Luapp-Edit-and-Run-on-iPhone.mp4 --out build/luapp-app-preview
```

Verify the trim points against the captured takes. The renderer decodes every frame and checks the output's size, frame rate, audio, and bitrate before publishing the local file.
