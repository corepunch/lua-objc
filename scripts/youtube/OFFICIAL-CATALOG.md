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
