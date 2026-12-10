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
Use Command-T to open a new tab. Click a Home shelf heading to open its full category, such as `/filter/gaming`; Back returns to the shelves.
**Shorts** uses horizontal shelves of portrait thumbnails, with no visible labels.
Click a shelf heading to open its portrait grid. Shorts have a separate portrait
watch layout.
Its feed uses recent embeddable YouTube search results tagged #shorts, not YouTube’s
personalized Shorts feed. The public Data API does not expose a Shorts flag; the app
uses duration, the player aspect ratio and the publish date to identify the format.
Regular watch shelves, Home charts, channel grids, For You and Subscriptions skip those matches, but keep
short landscape clips and videos with unknown dimensions. Search, History and saved
lists still let users open a specific Short.

## Account and subscriptions

The sidebar Account button opens a centered Sign In page. Create Account switches
the form in place and asks for a display name. Before creating an account, users
review and accept the app’s terms and privacy notice; the accepted revision and
time are saved with their Appwrite account. Signed-in users can view their
account, open Discovery Settings, or sign out. Command-comma also opens Discovery Settings. The app
starts with an anonymous account; register it to keep subscriptions and ratings
across devices, or sign in to an existing account. Choose Subscribe while watching a channel to add it to
this app's Subscriptions feed. The app persists its Appwrite login in its native session-cookie store, not
Keychain. An older Keychain session is not imported; sign in once to restore the
existing Appwrite library. These subscriptions and ratings are independent of
YouTube's own account; they are not imported from or synchronized to YouTube.
The feed shows up to 50 recent uploads, newest first. Home shows popular News,
Music and Gaming videos. Search and public metadata use the YouTube Data API key.
Pages showing YouTube content share a source footer at the end of their scrollable content.
The clickable [official YouTube attribution](https://developers.google.com/youtube/terms/branding-guidelines)
opens Home. Its two artwork variants keep the original logo pixels and clear
space; only surplus transparent canvas was trimmed. The copyright notice
covers the app, not the videos, and the footer links to YouTube's terms and the privacy policies for Google and Appwrite.

The Appwrite project uses eight private tables in `video-browser` for subscriptions,
ratings, playlists, playlist items, subscription groups, discovery preferences,
dismissals and opted-in watch events. Unique indexes prevent duplicate
subscriptions, ratings and saved items. These tables deny client writes and
grant row reads only to their owner. The `video-browser-data`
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

The two public, server-written tables, `catalog-channels` and `catalog-videos`,
hold official YouTube metadata. Deploy both functions and configure their secret
`YOUTUBE_API_KEY` variables. The private `video-browser-catalog` function has no
client execution permission. Set and verify its daily `interval=86400` after
deployment; the free plan supports this interval without a cron upgrade.

With Appwrite CLI 22.6.1, formatted string columns can fail during bulk table
push because the CLI uses legacy collection endpoints. Use the corresponding
`appwrite tables-db create-url-column` / `create-enum-column` commands instead.
Inspect the proposed diff before pushing; never accept destructive column
recreation merely to resolve a deployment mismatch.

## Discovery and library

The feature set serves four simple user stories:

- **Focused learner:** save a video to Watch Later and organize it into a playlist.
- **Channel follower:** open a channel's uploads and organize subscriptions into groups.
- **Curious explorer:** discover videos with an explanation of why each was suggested.
- **Privacy-conscious viewer:** choose interests without enabling synced watch history.

**For You** ranks a bounded catalog using subscriptions, liked channels, selected
interests and, only with consent, watched channels. It excludes dismissed,
disliked and currently playing videos. Results are limited to 24, with at most
three per channel; newer videos lead within each recommendation priority.
Liked-channel inference requires the rated video's metadata to be in the catalog.
This is explainable discovery, not YouTube's recommendation algorithm.

The catalog starts with eight curated education, science, music, gaming and news
channels and refreshes up to eight subscribed channels per request. It keeps ten
recent public uploads per channel, refreshes metadata after 24 hours and removes
metadata older than 29 days during daily maintenance. A global limit of 64
channels bounds storage to approximately 640 videos. It is not a whole-YouTube
crawler. `VIDEOBROWSER_CURATED_CHANNELS` can supply a comma-separated server-side
channel list. YouTube IDs are preserved in `videoId`; public catalog storage IDs
are prefixed because Appwrite disallows IDs starting with `-` or `_`.

**Watch Later**, playlists and subscription groups sync through the app's
Appwrite account. They do not modify the user's YouTube account. Removing a
playlist removes its items, not the videos or other playlists. Watch Later
cannot be renamed or deleted as an ordinary playlist.
The Playlists and Channels pages show a centered explanation and a management
button. Their lists, creation forms and group membership editing live in native
sheets, not inline panels. Playlist rename uses a pencil icon to open a sheet.
Discovery preferences and the player's playlist picker are sheets too; Cancel
discards their drafts. These tasks leave the underlying media page in place.
Sheets fit their content instead of reserving a fixed height. Management lists
grow with their rows up to a bounded native scroll region, and presentation
keeps the sheet within its parent window.

Synced watch history is **off by default**. Disabling it removes synced watch
events; events older than 30 days are pruned on subsequent history writes.
**Reset Discovery** clears interests, dismissals and synced history and disables
history personalization, while keeping subscriptions, ratings and playlists.
Local **History** and **Bookmarks** remain independent of these synced features.
No polling or background playback is added for discovery.

Click a thumbnail to play it in the current tab. Back returns to the source grid,
and Forward restores the same player. Use **File → New Search Tab** to open another tab.
Page headings and video grids scroll together on one native scrolling surface.
The full-width player keeps its 16:9 aspect ratio above up to 12 suggestions in a
four-column grid, followed by the description and comments. The video title and
channel appear in the title bar rather than being repeated below the player.
YouTube attribution sits on the right of the Suggested Videos heading.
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
