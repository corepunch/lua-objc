# Video Browser for Mac

Build the macOS runtime and open the app from the repository root.

```sh
make lua-objc build/AppKit.dylib
./lua-objc apps/youtube
```

For development builds, export `YOUTUBE_API_KEY` in your shell for live search, popular videos and
watch details. Use a key restricted to YouTube Data API v3.

Run `make youtube-desktop` once to install **Video Browser.app** on the Desktop.
Each fresh launch builds any changed native dependencies and loads Lua, templates
and assets directly from this checkout, including uncommitted changes. Quit
with Command-Q and reopen to pick up edits. Reinstall after moving the checkout,
changing the launcher or updating the API key. Keep Xcode installed.

For a standalone snapshot, run `make youtube-app`. The output is
`build/local/youtube/unsigned/VideoBrowser.app`. The app reads the bundled configuration, including when launched from Finder. Anyone with a copy of the app can extract it. The API key is required at build time.

Build the signed Mac App Store installer with a matching distribution profile
and the Apple Distribution and Mac Installer identities in the login keychain.

```sh
make store-package APP=youtube VERSION=1.0 BUILD_NUMBER=3 PROFILE=/path/to/VideoBrowser.provisionprofile
```

The editable English listing and measurement evidence live under
`store-assets/`. For the playback comparison, start each app alone with one
1060 × 750 window. Play the same film at automatic quality, wait 15 seconds
and take five samples about a second apart. Sum the physical footprints of
the app and the WebKit content, GPU and network processes in its macOS resource
coalition for each sample. Report the median of those sums in decimal MB.
The result describes that run only, including the watch page in Safari and
the embedded player in Video Browser.

**Home** is for searching and for recommendations. Enter a query in the field at its top and press
Return; clearing the field and pressing Return goes back. Signed in, Home shows the videos recommended
to the account, with the newest videos of the topics it follows between them. Guests without personalization see all 24 topics as they scroll.
Home starts with News, Music, Film, Comedy and Food. It uses popular charts for News, Music
and Gaming when available and recent channel uploads for the other shelves.
**Your Interests** (the button beside Home's search, or Command-comma) shows each topic with pictures of its
newest videos and a Follow button. The account page offers the same cards: they fill the page while the library
is small, and are a shelf once it is not. A topic's own page can follow it too. Each choice is saved at once.
**Categories** has a shelf of videos for each of 24 topics, loaded as you scroll down to it; its heading
opens the topic's page. A topic shows the newest uploads of a few channels, listed in
`helpers/Categories.lua`, without Shorts. It reads the channels' public feeds and requests duration and statistics in
one Data API batch per loaded shelf or opened topic. Use Command-T to open a new tab in the search field.
**Shorts** uses horizontal shelves of portrait thumbnails, with no visible labels.
Click a shelf heading to open its portrait grid. Shorts have a separate portrait
watch layout.
Its feed uses recent embeddable YouTube search results tagged #shorts, not YouTube’s
personalized Shorts feed. The public Data API does not expose a Shorts flag; the app
uses duration, the player aspect ratio and the publish date to identify the format.
Regular watch shelves, Home charts, channel grids, recommendations and Subscriptions skip those matches, but keep
short landscape clips and videos with unknown dimensions. Search, History and saved
lists still let users open a specific Short.

## How it is built

Video Browser is a manifest app with a root controller
([application architecture](../../docs/agents/application-architecture.md)):

```text
apps/youtube/
  app.xml        the pages, the sidebar's order and the Appwrite project
  routes.lua     gathers the route file of every page
  Controller.lua the app: services, account, menu bar, Settings, the windows
  controllers/   Tab (one window: page host, history, toolbar),
                 Navigation (sidebar), Sheets, watch/ (Player, WatchDetails)
  pages/         a folder per page (home/ search/ categories/ …): its route, with
                 its data and actions; loose files are the bases they share
  flows/         Groups (editing a group), LocalLibrary (history, bookmarks)
  models/        what an account keeps online, and what stays on this Mac
  helpers/       Categories, Shelves, VideoFormat, CommentAge
  services/      YouTube, the Subscriptions feed, Shorts, ChannelFeeds, ChannelUploads,
                 AccountRows, Recommendations, Library (local documents)
  views/         layouts/ sections/ sheets/ components/, and pages/ with the
                 same folder per page: its view and its toolbar; pages/shared/
                 holds the views several pages draw
```

Pages are independent: none requires another's files, which
`tests/youtube_layers.test.lua` checks. A page names its toolbar in its data
(`toolbar = {view = "pages/shared/SearchToolbar"}`) and the window shows it only
while that page is on screen. Home and its search results name the same one, so
the field stays as one replaces the other.

Every page is a route: the window asks it for `data(state)` and draws its
view; an action is a method of the route, followed by the same request. A
page of videos says which rows it wants (`pages/VideoRoute.lua`); when that
differs from what it last asked YouTube for, it asks again. Each window
builds its own pages and keeps where it has been as locations
(`/search/lua`, `/channel/UC…`, `/watch/<id>`), so Back and Forward return
to the answer the page had there without asking YouTube twice. The watch
page is a controller: it keeps one web view playing while the pages beside
it come and go.

## Account and subscriptions

Before any network requests, the first window asks the person to agree to the
current notice. The acceptance revision is stored on the Mac. Account offers
permanent deletion for guests and registered accounts. The signed-in function
checks the caller against Appwrite’s Account API, removes only that account’s
private rows with its JWT and uses `users.write` to remove that account last.
The catalog job has no user permissions. Bookmarks and local history remain on
the Mac. The [public notice and support page](https://corepunch.github.io/lua-objc/video-browser/)
is published from `web/video-browser/index.html`.

The sidebar Account button opens a welcome page that says what an account is for.
Continue with Apple opens the macOS authorization sheet after consent. The
data function verifies the Apple signature, app ID, expiry and single-use guest
challenge. It uses the Apple subject to find or create a separate account and
returns a short-lived Appwrite token. The Mac exchanges it for a session in
Keychain. Email matches never link accounts automatically.
To keep an existing library, sign in with email, then choose Link Apple Account
in the profile. The signed Apple email must match. A server-only row binds the
Apple subject to the existing user ID and creation time. The server label only
controls the profile button. Linking keeps the active session and library. Choose email
registration to retain guest rows. The catalog job prunes expired challenges.
Sign Mac builds with a profile that includes the Sign in with Apple capability.

Sign In, Create Account and Forgot Password are steps of that page, each with its
own location, so Back returns to the one before. A reset emails a 6-digit code
through Appwrite; entering it with a new password signs in. Create Account asks
for a display name. Before creating an account, users
review and accept the app’s terms and privacy notice; the accepted revision and
time are saved with their Appwrite account. Signed in, the page is
the person's library (`pages/account/Library.lua`): what synced, then shelves of
new uploads, channels, Watch Later, playlists and videos watched on this Mac,
with topics to follow, Edit Name, Sign Out and Delete Account. The name is shown in the sidebar. The app
starts with an anonymous account; register it to keep subscriptions and ratings
across devices, or sign in to an existing account. Choose Subscribe while watching a channel to add it to
this app's Subscriptions feed. The app persists its Appwrite login in its native session-cookie store, not
Keychain. An older Keychain session is not imported; sign in once to restore the
existing Appwrite library. These subscriptions and ratings are independent of
YouTube's own account; they are not imported from or synchronized to YouTube.
The feed shows up to 50 recent uploads, newest first. Search and public metadata use the YouTube Data API key.
Pages showing YouTube content share a source footer at the end of their scrollable content.
The clickable [official YouTube attribution](https://developers.google.com/youtube/terms/branding-guidelines)
opens Home. Its two artwork variants keep the original logo pixels and clear
space; only surplus transparent canvas was trimmed. The copyright notice
covers the app, not the videos, and the footer links to YouTube's terms and the privacy policies for Google and Appwrite.

The Appwrite project uses eight private tables in `video-browser` for subscriptions,
ratings, playlists, playlist items, subscription groups, discovery preferences,
dismissals and opted-in watch events. The app writes them itself through its
remote models (`models/`, [online data](../../docs/backend.md)): a signed-in
person creates rows, and each row can be read and changed by its owner alone.
A change shows at once and is undone, with a message, if Appwrite refuses it.
The rules live in the models: one row per subscription, rating and saved
item; unsubscribing takes a channel out of its groups; deleting a playlist
takes its items; turning history personalization off deletes the synced
watch events. Watch Later is a list of items under a fixed ID, with no
playlist row. The app does not include an Appwrite server API key.

The signed-in function in `backend/` serves Home's recommendations and account deletion. YouTube's API has no
recommendations, so the `video-browser-data` function ranks a shared catalog.
It reads the caller's rows with the caller's own Appwrite JWT, so row
security answers only that person's rows, and it writes nothing but the
catalog, with its own key. It needs `rows.read` and `rows.write` scopes and
execution permission for users.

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
- **Privacy-conscious viewer:** follow topics without enabling synced watch history.

**Home** requests recommendations from the authenticated `video-browser-data`
Appwrite function. The server ranks the shared catalog using subscriptions,
liked channels, selected interests and, only with consent, watched channels.
It excludes dismissed and disliked videos; with history
enabled, already watched videos are excluded too. Results are limited to 24, with at most
three per channel; newer videos lead within each recommendation priority.
Liked-channel inference requires the rated video's metadata to be in the catalog.
This is explainable discovery, not YouTube's recommendation algorithm.

The trial catalog has a rolling limit of **1,000 videos and 1,000 channels**.
A request for recommendations only brings its own channels up to date: eight curated
channels and up to sixteen subscribed or consented-history channels, each
when its metadata is older than 24 hours. It asks Appwrite for those channels
alone, removes nothing, and still answers from the stored catalog when
YouTube is unreachable or out of quota. One channel that fails is reported
and tried again next time; the others are saved.
Daily maintenance (`video-browser-catalog`) does the rest: it removes
channels not refreshed for 29 days together with their videos, rotates through the 64 least recently refreshed
catalog channels, discovers their latest ten uploads, revalidates existing
videos instead of discarding the imported seed, and trims the catalog to its
limit. The categories both functions and the importer file a video under are
one list, `backend/categories.json`. Each name is a topic of the app, or two joined by
" & ", which following either topic matches (`tests/youtube_layers.test.lua` checks it).
New uploads from a followed or consented-history channel can therefore appear
in the recommendations without following a Google account.
It is not a whole-YouTube crawler.
`VIDEOBROWSER_CURATED_CHANNELS` can supply a comma-separated server-side
channel list.

Catalog rows store only what cannot be derived. A video's row ID is `v` plus
its YouTube ID (Appwrite disallows IDs starting with `-` or `_`), so there is no
`videoId` column; a video row holds `title`, `channelId`, `category` and
`publishedAt`. Thumbnail URLs are built from the ID, the channel title is joined
from `catalog-channels` when recommending, and a channel's uploads playlist is
`UU` plus its ID after `UC`. Rows carry no permissions of their own: the tables'
`read("any")` makes them public. Channel avatar URLs are stored because they
cannot be derived.

### Import the 1,000-video trial

The seed uses the publisher's pinned GitHub snapshot of
[YouTube Trending Video Dataset](https://www.kaggle.com/datasets/rsrishav/youtube-trending-video-dataset)
by Rishav Sharma, declared **CC0-1.0** in its
[dataset metadata](https://github.com/rsrishav/youtube_trending_data/blob/a8605a6db90fa0dc1842aa71eaa1762f2be7483e/dataset-metadata.json).
The snapshot is historical and US-trending-biased, not a representative sample
of YouTube. Only candidate IDs come from it: titles, channels, artwork and
duration are refreshed through YouTube's official API before import.
This compilation license does not grant rights to the underlying videos.

Deploy both updated functions before importing, so the old 64-channel limit
cannot remove the seed. With the Appwrite CLI installed and
`APPWRITE_API_KEY` in the repository's ignored `.env` (which wins over the shell's, as
that may belong to another project):

```sh
python3 scripts/youtube/import_catalog.py --dry-run
python3 scripts/youtube/import_catalog.py
```

The importer requires exactly 1,000 unique available videos, caps the initial
seed at ten videos per channel, uploads public metadata in batches, and verifies
every uploaded ID in Appwrite. It uses isolated CLI credentials and never
writes keys to the seed file (`build/youtube-catalog-seed.json`).
YouTube API credentials come from the environment, `.env`, or the existing
standalone app's bundled public key.

**Watch Later**, playlists and subscription groups sync through the app's
Appwrite account. They do not modify the user's YouTube account. Removing a
playlist removes its items, not the videos or other playlists. Watch Later
cannot be renamed or deleted as an ordinary playlist.
The Playlists and Channels pages show a centered explanation and a management
button. Their lists, creation forms and group membership editing live in native
sheets, not inline panels. Playlist rename uses a pencil icon to open a sheet.
The player's playlist picker is a sheet too; Cancel
discards its draft. These tasks leave the underlying media page in place.
Sheets fit their content instead of reserving a fixed height. Management lists
grow with their rows up to a bounded native scroll region, and presentation
keeps the sheet within its parent window.

Synced watch history is **off by default**. Disabling it removes synced watch
events; events older than 30 days are pruned on subsequent history writes.
**Reset…** on Your Interests clears interests, dismissals and synced history and disables
history personalization, while keeping subscriptions, ratings and playlists.
Local **History** and **Bookmarks** remain independent of these synced features.
No polling or background playback is added for discovery.

Click a thumbnail to play it in the current tab. Back returns to the source grid,
and Forward restores the same player. Use **File → New Search Tab** to open another tab.
Page headings and video grids scroll together on one native scrolling surface.
The player reaches the top of the window. With the sidebar hidden, the toolbar
offers Home, Categories and Account, with a search field at the right: typing leaves the page
or video alone, and Return opens the results. Back shares one capsule with the sidebar toggle;
**Go → Back** (⌘[) and **Go → Forward** (⌘]) follow the window's history.
It uses 4:3 when YouTube reports that format and defaults to 16:9 otherwise.
The video fills the width until it reaches the height of the watch pane, then
stays centered with black space on either side. Shorts also fit the visible
height. The title, channel and video controls scroll with the video
above the suggestions, description and comments.
Selecting another thumbnail reuses the same player. Playback continues when
another app is active or covers the window. It suspends when you return to
results, switch tabs, minimize the window or hide the app; closing the tab releases the player.
YouTube’s embedded player provides play, pause, seeking, captions, settings and fullscreen.
Descriptions, public comments, and replies use the Data API key and load
independently of playback.
Use the controls below the video to like, dislike, or share the current video. The **Video**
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
