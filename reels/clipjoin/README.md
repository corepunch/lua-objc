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
