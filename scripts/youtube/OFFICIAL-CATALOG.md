# Planning a larger For You seed

This tool accepts a reviewed manifest of separately sourced channel references.
It follows each channel's official uploads playlist through the YouTube Data
API. It does not crawl YouTube pages, import third-party scrapes, deploy,
change billing, or write to Appwrite.

Example manifest:

```json
[
  {
    "channel_id": "UCAAAAAAAAAAAAAAAAAAAAAA",
    "source": "editor-selected",
    "evidence": "Internal provenance reference for a manually selected channel."
  }
]
```

The example ID is synthetic. Use a creator-supplied link or independently
editor-selected link, and record enough provenance to review; labels are not
proof of rights. Do not put personal contact details into the manifest.
Use a private working directory for it, the state database, and exports.

```sh
# Checks input and prints a budget, without network, credentials or file writes.
python3 scripts/youtube/plan_official_catalog.py approved-channels.json --pages 10 --daily-calls 30

# Explicit API collection, with YOUTUBE_API_KEY already set securely.
python3 scripts/youtube/plan_official_catalog.py approved-channels.json \
  --collect --state official-seed.sqlite --pages 10 --daily-calls 30 \
  --output official-seed-review.jsonl

python3 -m unittest discover -s scripts/youtube -p 'test_plan_official_catalog.py' -v
```

Use the same state file for subsequent runs. The configured daily budget is
shared only by runs using that file, not by other clients of the same Google
project. Reserve headroom for existing app traffic. One work unit visits at
most one page per channel per invocation, up to 50 IDs per page, and costs
up to three calls: channel, upload playlist, video metadata. Circulate through
least-recently visited channels first. The cursor advances only after a page
has been committed. Errors stop the run and count the attempted request; there
is no automatic retry against one failing endpoint. The tool checks live
public and embeddable status, but cannot guarantee availability in all regions.

Export is for review or isolated staging. Each JSONL record separates the
Appwrite-shaped `row` from its provenance and expiry. Do not upload the raw
export to production: today's public catalog schema does not enforce per-row
expiry. Purge expired local snapshots separately; re-running collection purges
expired staged metadata, not copies of past exports. Before any real import,
require a verified refresh/delete path, quotas/plan headroom, index and ranking
tests, and the intended use confirmed against YouTube's terms. Availability of
an API endpoint or a dataset license does not authorize caching at catalog scale.

- [YouTube API developer policies](https://developers.google.com/youtube/terms/developer-policies)
- [YouTube API quota calculator](https://developers.google.com/youtube/data/determine_quota_cost)
- [Appwrite read and write counts](https://appwrite.io/docs/advanced/billing/database-reads-and-writes)

## Candidate reference sources

[Wikidata's structured data is CC0](https://www.wikidata.org/wiki/Wikidata:Licensing).
Direct public Wikidata Query Service counts on 2026-12-18 returned 90,818
distinct truthy [video IDs (P1651)](https://www.wikidata.org/wiki/Property:P1651)
and 161,562 distinct truthy [channel IDs (P2397)](https://www.wikidata.org/wiki/Property:P2397).
These are separate inventories, not a joined video/channel catalog. Counts
do not establish availability, selection quality, or how every claim was
obtained. Review a small source-traceable slice as editor-selected seeds
before a pilot; neither the query nor this script is a bulk import licence.

## Wikidata P1651 references pilot

Pick up to 50 reviewed, canonical Wikidata QIDs; this is not a scrape or a
whole-Wikidata crawl. The tool reads non-deprecated structured [P1651 statements](https://www.wikidata.org/wiki/Property:P1651)
and ties every deduplicated video ID to the statement ID, entity revision,
rank, and any supported role, language, or channel qualifiers. Qualifiers are
CC0 statement evidence, not official video metadata.
[Wikidata's CC0 statement-data license](https://www.wikidata.org/wiki/Wikidata:Licensing)
does not license video, audio, images, or metadata retrieved from YouTube.
The choice of QIDs is editorial; preserve the revision-pinned references for review.

```sh
# Explain the proposed work with no network or writes.
python3 scripts/youtube/plan_wikidata_catalog.py Q1 Q2 --max-videos 250

# Replace these illustrative QIDs with reviewed canonical QIDs.
# Use a descriptive WIKIDATA_USER_AGENT with operator contact details.
python3 scripts/youtube/plan_wikidata_catalog.py Q1 Q2 \
  --fetch-wikidata --max-videos 250 --references-out pilot-refs.json

# A saved wbgetentities payload can be used without calling Wikidata:
python3 scripts/youtube/plan_wikidata_catalog.py Q1 Q2 \
  --snapshot entities.json --references-out pilot-refs-offline.json
```

For an explicitly approved availability check, supply a YouTube API key in
the environment and add `--youtube-calls 5 --metadata-out pilot-yt.json` to
a command with a fresh `--references-out` path. This asks official
`videos.list` about at most 50 IDs per call, and only retains public,
embeddable returns not geo-blocked in Germany in a separate expiring review
file. There are no Appwrite
writes and no caller/account data. Reserve Google quota and do not use
parallel runs to bypass the limit. The limit here is per invocation. Both
outputs are exclusively created and should remain private until reviewed;
only the Wikidata evidence file carries CC0 provenance. Do not treat
`channel_title` as a complete channel-table record. This step does not
replace a live retention gate or prove playback availability in every region.

Run the offline tests with `python3 -m unittest discover -s scripts/youtube -p 'test_plan*catalog.py' -v`.

The channel collector resets a stale playlist cursor for only that channel
and defers it until the next Pacific quota day. A specifically inaccessible
playlist is also deferred. Both count attempted requests, preserve previously
committed rows until their normal expiry, and allow healthy channels to
progress in the same run. Authentication, quota and other failures still stop.

## Stage verified metadata only

After independently provisioning a staging project with the reviewed
`video-browser` catalog tables and their additive per-row `verifiedAt` and
`expiresAt` datetime fields, validate both separate pilot artifacts:

```sh
python3 scripts/youtube/stage_wikidata_catalog.py pilot-refs.json pilot-yt.json \
  --staging-project STAGING_PROJECT_ID
```

This dry run needs no key and makes no requests. To deliberately execute on
staging, set `VIDEOBROWSER_STAGING_PROJECT` to that independently configured
ID and supply a staging-only row key as `VIDEOBROWSER_STAGING_APPWRITE_KEY`
through the secure environment, then append
`--apply --confirm-staging-project STAGING_PROJECT_ID`.
The known production ID is rejected even with matching flags or credentials.
Use the staging project's correct Appwrite Cloud endpoint. Batches are
bounded and use deterministic upsert IDs; partial success is possible across
batches, so verify staging before retrying an ambiguous run.

Only current, DE-checked official metadata is uploaded. An official channel
title is required; no synthetic title or image is substituted. Keep the
separate CC0 provenance file as the pilot's audit manifest; no provenance is
written into the API metadata tables. Verify staging expiry filtering,
maintenance and retention before enabling traffic; expiry fields alone do
not remove rows. The upload path was tested using simulated responses, not
live credentials.

Run all offline intake tests:
`python3 -m unittest discover -s scripts/youtube -p 'test_*catalog.py' -v`.
