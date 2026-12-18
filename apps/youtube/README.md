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

## How it is built

Video Browser is a manifest app with a root controller
([application architecture](../../docs/agents/application-architecture.md)):

```text
apps/youtube/
  app.xml        the pages, the sidebar's order and the Appwrite project
  routes.lua     pages/Browse, pages/Library, pages/Collections, pages/Account
  Controller.lua the app: services, account, menu bar, Settings, the windows
  controllers/   Tab (one window: page host, history, toolbar), Player
                 (the watch page), Navigation (sidebar), Sheets, WatchDetails
  pages/         routes: what a page asks for, its data and its actions
  flows/         Groups (editing a group), LocalLibrary (history, bookmarks)
  models/        what an account keeps online, and what stays on this Mac
  helpers/       Categories, Shelves, VideoFormat, CommentAge
  services/      YouTube, the Subscriptions feed, Shorts, ChannelUploads,
                 AccountRows, Recommendations, Library (local documents)
  views/         layouts/ pages/ sections/ sheets/ components/
```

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
dismissals and opted-in watch events. The app writes them itself through its
remote models (`models/`, [online data](../../docs/backend.md)): a signed-in
person creates rows, and each row can be read and changed by its owner alone.
A change shows at once and is undone, with a message, if Appwrite refuses it.
The rules live in the models: one row per subscription, rating and saved
item; unsubscribing takes a channel out of its groups; deleting a playlist
takes its items; turning history personalization off deletes the synced
watch events. Watch Later is a list of items under a fixed ID, with no
playlist row. The app does not include an Appwrite server API key.

The only server code is For You (`backend/`). YouTube's API has no
recommendations, so the `video-browser-data` function ranks a shared catalog.
It reads the caller's rows with the caller's own Appwrite JWT, so row
security answers only that person's rows, and reads only the shared catalog
with its own key. It needs `rows.read` scope and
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
hold official YouTube metadata. The recommendation function only needs
`rows.read`; it neither calls YouTube nor writes to either table. The private
`video-browser-catalog` job accepts no client execution. Disable the old deployed
trial schedule before any larger import; the new job explicitly skips
maintenance unless `VIDEOBROWSER_CATALOG_MODE=trial` is set on that job.
Only the trial job requires the secret `YOUTUBE_API_KEY`; check the schedule
unit against the live Console before enabling it in a trial environment.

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

**For You** requests recommendations from the authenticated `video-browser-data`
Appwrite function. The server ranks the shared catalog using subscriptions,
liked channels, selected interests and, only with consent, watched channels.
It excludes dismissed and disliked videos; with history
enabled, already watched videos are excluded too. Results are limited to 24, with at most
three per channel; newer videos lead within each recommendation priority.
Liked-channel inference requires the rated video's metadata to be in the catalog.
This is explainable discovery, not YouTube's recommendation algorithm.

For You pulls candidates by priority from channel/date, category/date and
global date indexes. Liked IDs are resolved separately so an old like can
still boost its channel. It paginates through dismissed, disliked and
overrepresented clips rather than assuming the first 24 fetched are
eligible; it preserves the existing rank order within equal timestamps
when the tie fits the budget. It caps a priority bucket at eight 48-row
pages and stops fetching from it if that budget is reached. This bounds
candidate pages to 40 and liked-ID pages to four per request. A sparse or heavily
excluded catalog can return fewer than 24 videos. The whole request is
read-only: a user's subscriptions or opted-in history can affect their own
ranking but cannot add channels or videos to the public catalog.

The legacy trial maintenance job caps videos and channels at 1,000 each;
when enabled deliberately on a trial environment it refreshes curated and
least-recently refreshed channels and prunes 29-day stale rows. It is not a
large-catalog retention strategy. Before any scaled import, verify source
and YouTube API terms, install an independently budgeted source-specific
refresh/expiry worker, verify that the trial job is off, and confirm the
indexes and bounded results on staging. An official API response or an
open dataset license does not by itself clear large-scale aggregation:
review the [YouTube API Developer Policies](https://developers.google.com/youtube/terms/developer-policies)
for the proposed storage, aggregation and cross-user use, and obtain any
required approval before importing. Published date is not a metadata
refresh timestamp. Do not retry import with a bigger limit or deploy an
unbounded task as a fallback.

### Staging pilot: expiring metadata

Set `VIDEOBROWSER_CATALOG_MODE=pilot` and
`VIDEOBROWSER_PILOT_PROJECT_ID=<disposable Appwrite project ID>` on the
staging recommendation function. An unset, mismatched, or production target
is rejected in pilot mode. Deploy the additive columns and expiry indexes
first. Keep both staging catalog tables non-public (remove `read("any")`
on this disposable project's tables; the recommendation function reads
with its own scoped key). This prevents stale metadata bypassing the
recommendation gate through direct public table reads. Leave trial data
and the production project untouched.

For freshly checked metadata only, copy `verified_at` to `verifiedAt`
and `metadata_expires_at` to `expiresAt`. Keep source references and
license evidence separately. The pilot refuses absent, invalid,
future-verified, expired, or over-29-day metadata in candidate, liked-ID
and channel-title reads; it never falls back to unverified trial data.
An unverified or missing channel title is omitted, not fabricated.
Delete expired rows and keep queries/read budgets in check with a
separate verified maintenance worker or destroy the disposable staging
data at pilot completion. The runtime gate is not storage deletion.

The first wave can query up to 192 subscribed channels in deterministic
channel-ID order; opted-in history channels are ordered by latest visit.
The eight-page per-tier budget still applies, so this is not unlimited
fan-out or full-scan parity. Subscriptions missing from the catalog do
not trigger background or cross-account ingestion; the remaining
eligible catalog remains available to recommend.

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
`VIDEOBROWSER_APPWRITE_API_KEY` in the repository's ignored `.env`:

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
