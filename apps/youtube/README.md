# Video Browser prototype

Build the macOS runtime and open the prototype from the repository root.

```sh
make lua-objc build/AppKit.dylib
./lua-objc apps/youtube
```

For development builds, export `YOUTUBE_API_KEY` in your shell for live search, popular videos and
watch details. Use a key restricted to YouTube Data API v3. To build the
standalone macOS app, run `make youtube-app`. The output is
`build/local/youtube/unsigned/VideoBrowser.app`. The app reads the bundled configuration, including when launched from Finder. Anyone with a copy of the app can extract it. The API key is required at build time.

Choose **Search** in the sidebar, enter a query in the top bar, and press Return.
Use Command-T to open a new tab.
The grids show YouTube’s returned videos, including short, square and portrait
videos. Duration and aspect ratio never exclude a result.

## Account and subscriptions

The Account button opens the Appwrite account page. The app starts with an anonymous
account; register it to keep subscriptions and ratings across devices, or sign in
to an existing account. Choose Subscribe while watching a channel to add it to
this app's Subscriptions feed. These subscriptions and ratings are independent of
YouTube's own account; they are not imported from or synchronized to YouTube.
The feed shows up to 50 recent uploads, newest first. Home shows popular News,
Music and Gaming videos. Search and public metadata use the YouTube Data API key.
The artwork next to results and video details is YouTube's
[official API attribution](https://developers.google.com/youtube/terms/branding-guidelines).

The Appwrite project uses private `subscriptions` and `video-ratings` rows in
`video-browser`. Their unique `(userId, channelId)` and `(userId, videoId)` indexes
prevent duplicates. Both tables deny client writes. The `video-browser-data`
function in `backend/` verifies the user's Appwrite JWT and owns writes; it
needs `rows.read` and `rows.write` scopes and execution permission for users.
Deploy that function before using subscriptions or ratings. The app does not
include an Appwrite server API key.

Generate the Appwrite CLI configuration for a project (the generated file
contains only public configuration, never an API key):

```sh
./lua-objc apps/youtube/backend/schema.lua PROJECT_ID https://fra.cloud.appwrite.io/v1 build/video-browser.appwrite.json
```

For deployment, use a project API key with database, table, column, index and
function read/write scopes, plus `rows.read` and `rows.write` for the function's
dynamic key. Configure the deployment credential separately from the project
configuration; do not put a key in this file, the generated configuration, or
the app bundle. Verify the CLI is authenticated to the intended account before
pushing: an existing CLI login can take precedence over a shell variable.

Click a thumbnail to play it in the current tab. Back returns to the source grid,
and Forward restores the same player. Use **File → New Search Tab** to open another tab.
Page headings and video grids scroll together on one native scrolling surface.
The full-width player keeps its 16:9 aspect ratio above its title and up to 12
suggestions in a four-column grid, followed by the description and comments.
Selecting another thumbnail reuses the same player. Playback continues when
another app is active or covers the window. It suspends when you return to
results, switch tabs, minimize the window or hide the app; closing the tab releases the player.
YouTube’s embedded player provides play, pause, seeking, captions, settings and fullscreen.
Descriptions, public comments, and replies use the Data API key and load
independently of playback.
Use the video toolbar to like, dislike, or share the current video. The **Video**
menu also offers Bookmark and Copy Video Link. Ratings are saved in the Appwrite account. Bookmarks are saved on this Mac. Open **Bookmarks** in the sidebar
to play a saved video. **History** shows videos opened in this app over the past
30 days and can be cleared locally.

## Memory benchmark

```sh
python3 scripts/youtube-benchmark/measure.py
```

The benchmark uses 25 fixture results per tab with actual thumbnails. It takes
the median of three macOS `footprint` samples after one search tab, after ten
search tabs, and during verified playback in the tenth tab.
Totals add the app footprint and WebKit processes that appeared during the
run. Run it separately from other UI tests so their WebKit processes cannot
enter the measurement. The optional `--captures <directory>` saves window
screenshots and layout dumps. Duration badges in the captures use fixture
values.
