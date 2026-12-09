# Video Browser prototype

Build the macOS runtime and open the prototype from the repository root.

```sh
make lua-objc build/AppKit.dylib
./lua-objc apps/youtube
```

Live search, popular videos, and duration badges use a key restricted
to YouTube Data API v3. Video Browser reads the `youtube.dataApiKey` entry in
the runtime's macOS Keychain. Set `YOUTUBE_API_KEY` in the environment to
override it for a launch. Popular videos and search work while signed out.
Press Return to submit a search and use Command-T to open a search tab.
The grids hide square and portrait videos up to three minutes long, plus short
videos whose aspect ratio YouTube does not provide.

## Google sign-in

The top-right **Sign in** button opens Google's account chooser in the default
browser. Grant read-only access to YouTube to show your channel picture in the
toolbar and recent uploads from subscriptions in the main grid. Home opens
Subscriptions when connected and Popular on YouTube when signed out. The
Subscriptions toolbar button connects your account or refreshes the feed.
The first videos appear as channels respond. Recent results are shared across
tabs for five minutes. The app restores the session on launch using a refresh token and the
last profile saved in macOS Keychain. Click the picture to sign out.

Create or reuse a **Desktop app** OAuth client under
[Google Cloud OAuth clients](https://console.cloud.google.com/auth/clients).
For an OAuth project in **Testing**, add the Google account that owns the
YouTube subscriptions under **Audience → Test users**. Google may expire a
test session after seven days when it includes YouTube read-only access.
Video Browser reads the installed client configuration from the
`youtube.googleOAuthDesktopClient` entry in the runtime’s macOS Keychain.
To use another Desktop app client, download its JSON to a location outside this
repository and launch from the repository root with the file path.

```sh
YOUTUBE_OAUTH_CLIENT_FILE="$HOME/Downloads/client_secret.json" ./lua-objc apps/youtube
```

Google sign-in requests basic profile access and the `youtube.readonly` scope.
The subscriptions grid shows up to 50 recent uploads, newest first. Live search
and the public popular-video chart use the separate YouTube Data API key.
The artwork next to results and video details is YouTube's
[official API attribution](https://developers.google.com/youtube/terms/branding-guidelines).

Click a thumbnail to open the shared Video tab in the same tab strip. The
Back button returns to the source grid, and Forward returns to the video.
Selecting another thumbnail in the rail reuses the same player. Playback
suspends when the Video tab is hidden, and closing the tab releases the player.
The Video tab fits the player at 16:9 as the window resizes.
Its toolbar has Like, Bookmark, and Copy Video Link actions. Likes and bookmarks
are saved on this Mac in Video Browser. Open **Bookmarks** from the search toolbar
to play a saved video.

## Memory benchmark

```sh
python3 scripts/youtube-benchmark/measure.py
```

The benchmark uses 25 fixture results per tab with actual thumbnails. It takes
the median of three macOS `footprint` samples after one search tab, after ten
search tabs, and during verified playback in the additional Video tab.
Totals add the app footprint and WebKit processes that appeared during the
run. Run it separately from other UI tests so their WebKit processes cannot
enter the measurement. The optional `--captures <directory>` saves window
screenshots and layout dumps. Duration badges in the captures use fixture
values.
