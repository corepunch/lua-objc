# Clip Join

Clip Join is a small iPhone and iPad editor for assembling one movie. Pick videos from Photos, put them in order, and tap Export to share an MP4. New projects open in portrait. Use the Format button in the bottom toolbar to switch to square or landscape. Hold and drag a clip thumbnail to reorder it, tap a clip to seek and select it, then tap the scissors to trim or remove it. Open Filters from the bottom toolbar and swipe through the square thumbnails to choose a look for the whole movie. The panel names the current look and marks its tile. Use the iOS share sheet to save or send the result.

The editor uses a dark appearance. Tap a format tile to preview the movie, then confirm or cancel. The portrait preview extends to the top edge with the status bar hidden. AVKit can crop up to 8% of the project canvas to fill the preview pane when their shapes are close. Preview size stays the same when switching between clips, filters, and trim. The trim preview uses the project framing, and its filmstrip samples the full source clip. Drag either yellow handle to change its range, or scrub the frames to move the white playhead. The main filmstrip moves beneath a fixed central playhead. Dragging pauses playback and updates the preview as you scrub. The bottom row shows the total duration and holds the editing and export buttons.

```sh
make ipad-simulator APP=clipjoin
make ios-run APP=clipjoin DEVICE="Your iPhone Simulator"
./lua-objc --test tests/clipjoin.test.lua
```

AVFoundation reads the selected videos and composes their trimmed ranges. When untrimmed clips already match the project format and share compatible video and audio tracks, export copies their compressed samples into the MP4 at source resolution. For movies that need rendering, portrait, square and landscape use 1080×1920, 1080×1080 and 1920×1080 respectively. Clips fill the selected format with a centered crop when their aspect ratios differ. Audio follows the edit unless the user mutes the movie. AVKit plays the composition and Core Image applies the selected filter during playback and export. All export processing runs on the device.

Tap the text-format icon to add a caption or an emoji sticker. The overlay tools replace the usual bottom controls while you edit. Select any overlay to edit, resize, or remove it. Drag on the preview to place it or use the arrow buttons for small adjustments. Overlays stay visible throughout the movie and appear in both preview and exported video. Filters change the look of the movie behind the overlays.

The edit is held in memory. Save or share the exported file before closing the app. Photos can download a cloud-only source during import.

The screenshot fixture photos and four short portrait MP4s live in `References/DemoMedia/`. The source manifest records the photographer, original photo and Unsplash license. Those assets stay outside the app bundle.

## What people asked for

| Request | Clip Join |
| --- | --- |
| Join phone clips in a few taps so they play as one file. [Reddit request](https://www.reddit.com/r/shortcuts/comments/1cf2uab/needhelp_combine_several_videos_in_3_clicks/) · [Apple Community](https://discussions.apple.com/thread/7187595) | Ordered multi-select, straight cuts, and a single export action. |
| Keep vertical clips vertical and avoid unwanted cropping. [Vertical clip request](https://www.reddit.com/r/iphonehelp/comments/gbr4b3) · [Mixed aspect ratio request](https://www.reddit.com/r/VideoEditing/comments/vga4oy) | The chosen format sets the orientation and each clip fills it with a centered crop when needed. |
| Cut unnecessary footage and avoid watermarks or account creation. [Trim and splice request](https://www.reddit.com/r/NewTubers/comments/102p1gk/whats_a_good_video_editing_app_to_splice_and_add/) · [Account and Files request](https://www.reddit.com/r/ios/comments/1rgq0zu/simple_video_editing_app/) | Per-clip end trims, local processing, and watermark-free export without an account. |
| Start from Files and keep the original quality. [Files request](https://www.reddit.com/r/iphone/comments/1k9txn6/merge_video_files/) · [Quality request](https://www.reddit.com/r/VideoEditing/comments/xwpg1y) | Import uses the Photos video picker. Compatible clips join at source quality. |
| Get a quick result with an optional look. [Apple Photos filters](https://support.apple.com/en-lamr/guide/iphone/iphb08064d57/ios) | One filter applies across the whole movie. All 24 Orion looks are available, with Original as the unfiltered choice. |

Public X/Twitter search yielded no posts with enough verifiable context to include. Reddit and Apple Community provided the direct requests. Product pages were used as design references.

## Interface references

- [JoinClip](https://www.joinclip.app/en) uses a pick, order, and save sequence. Clip Join uses a single ordered list and leaves editing controls beside the clip they change.
- [Apple Photos video editing](https://support.apple.com/en-lamr/guide/iphone/iph1d1344a2d/ios) puts playback and simple edits within reach. Clip Join uses Apple’s player and one movie-level filter control.
- [Apple’s button guidance](https://developer.apple.com/design/human-interface-guidelines/buttons) calls for 44-point hit regions and a prominent primary action. Clip Join emphasizes Export and places Add and Edit below the timeline.
- [Orion Image Editor](https://corepunch.github.io/orion-ui/examples.html) supplies the look references. Its catalog lives under `apps/imageeditor/share/filters/` in Orion UI.
- [Apple lists iMovie at 702.6 MB](https://apps.apple.com/us/app/imovie/id377298193). Its feature set includes Magic Movie, Storyboards, titles, effects, and bundled creative content such as styles and soundtracks. Those help explain the wider footprint. Apple’s listing does not publish a breakdown by component.
