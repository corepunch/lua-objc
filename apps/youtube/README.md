# Video Browser prototype

Build the macOS runtime and open the prototype from the repository root.

```sh
make lua-objc build/AppKit.dylib
./lua-objc apps/youtube
```

For development builds, export `YOUTUBE_API_KEY` in your shell for live search, popular videos and
watch details. Use a key restricted to YouTube Data API v3. Configure the Desktop OAuth client below. To build the
standalone macOS app, run `make youtube-app`. The output is
`build/local/youtube/unsigned/VideoBrowser.app`. The app reads the bundled configuration, including when launched from Finder. Anyone with a copy of the app can extract it. Both values are required at build time.

Choose **Search** in the sidebar, enter a query in the top bar, and press Return.
Use Command-T to open a new tab.
The grids show YouTube’s returned videos, including short, square and portrait
videos. Duration and aspect ratio never exclude a result.

## Google sign-in

**Sign In** at the bottom of the sidebar opens Google's account chooser in the default
browser. Grant read-only access to YouTube to show your channel picture in the
sidebar and recent uploads from subscriptions in the main grid. Home opens
Subscriptions when connected and Popular on YouTube when signed out.
Choose **Subscriptions** to connect your account or refresh the feed.
The first videos appear as channels respond. Recent results are shared across
tabs for five minutes. The app restores the session on launch using a refresh token and the
last profile saved in an app-owned persistent cookie. Signing out clears that cookie. Click the picture to sign out.

Create or reuse a **Desktop app** OAuth client under
[Google Cloud OAuth clients](https://console.cloud.google.com/auth/clients).
For an OAuth project in **Testing**, add the Google account that owns the
YouTube subscriptions under **Audience → Test users**. Google may expire a
test session after seven days when it includes YouTube read-only access.
Export the path to the downloaded client JSON before running the app from
source or building it. The standalone app includes the desktop client ID
and client secret. Personal refresh tokens are created on sign-in and stay
on the user's Mac.

```sh
export YOUTUBE_OAUTH_CLIENT_FILE="$HOME/Downloads/client_secret.json"
make youtube-app
```

Google sign-in requests basic profile access and the `youtube.readonly` scope.
The subscriptions grid shows up to 50 recent uploads, newest first. Live search
and the public popular-video chart use the separate YouTube Data API key.
The artwork next to results and video details is YouTube's
[official API attribution](https://developers.google.com/youtube/terms/branding-guidelines).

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
menu also offers Bookmark and Copy Video Link. Ratings and bookmarks are saved
on this Mac in Video Browser. Open **Bookmarks** in the sidebar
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
