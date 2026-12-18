"""Validate a Wikidata pilot and optionally upsert only to a named staging project."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import urllib.error
import urllib.request

from plan_official_catalog import CHANNEL, TTL, VIDEO, stamp
from plan_wikidata_catalog import LICENSE, MAX_VIDEOS, P1651, QID

PRODUCTION = "6b1aac3600236f2fda21"
DATABASE = "video-browser"
PROJECT = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,35}\Z")
ENDPOINTS = ("https://fra.cloud.appwrite.io/v1", "https://cloud.appwrite.io/v1")
TABLES = ("catalog-channels", "catalog-videos")
BATCH = 50
MAX_INPUT = 8 * 1024 * 1024
ROW_KEYS = {"$id", "title", "channelId", "category", "publishedAt"}


def read_rows(path):
    if path.stat().st_size > MAX_INPUT:
        raise ValueError("Artifact exceeds the staging pilot size limit.")
    items = json.loads(path.read_text())
    if not isinstance(items, list) or len(items) > MAX_VIDEOS:
        raise ValueError(f"Expected an array of at most {MAX_VIDEOS} records.")
    return items


def timestamp(value):
    if not isinstance(value, str):
        raise ValueError("Expected an ISO-8601 timestamp.")
    date = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if date.tzinfo is None:
        raise ValueError("Expected an explicit timestamp timezone.")
    return date.astimezone(timezone.utc)


def string_field(value, size):
    return isinstance(value, str) and 0 < len(value) <= size and bool(value.strip())


def provenance_ids(refs):
    known = set()
    for ref in refs:
        identifier = ref.get("video_id", "")
        if (ref.get("source") != "wikidata-structured-statement" or not isinstance(identifier, str)
                or not VIDEO.fullmatch(identifier) or identifier in known):
            raise ValueError("Invalid or duplicate Wikidata reference.")
        ev = ref.get("evidence")
        if not isinstance(ev, list) or not ev:
            raise ValueError("Missing Wikidata statement evidence.")
        for row in ev:
            qid, revision = row.get("item", ""), row.get("revision")
            if (not isinstance(qid, str) or not QID.fullmatch(qid) or type(revision) is not int or revision <= 0
                    or row.get("license") != LICENSE or row.get("property") != P1651
                    or row.get("rank") not in {"normal", "preferred"}
                    or not re.fullmatch(qid + r"\$[\w-]{36}", row.get("statement", ""))
                    or row.get("url") != f"https://www.wikidata.org/w/index.php?title={qid}&oldid={revision}"):
                raise ValueError("Wikidata statement evidence is incomplete or invalid.")
        known.add(identifier)
    return known


def build_plan(refs, metadata, now):
    known = provenance_ids(refs)
    channels, videos, seen = {}, [], set()
    expired = 0
    for doc in metadata:
        identifier = doc.get("video_id")
        if (doc.get("source") != "youtube-data-api" or doc.get("region") != "DE"
                or not isinstance(identifier, str) or identifier not in known or identifier in seen):
            raise ValueError("Metadata must be unique, official, Germany-checked, and have matching provenance.")
        seen.add(identifier)
        verified, expires = timestamp(doc.get("verified_at")), timestamp(doc.get("metadata_expires_at"))
        if not verified <= now or not verified < expires <= verified + TTL:
            raise ValueError("Official metadata verification or expiry is invalid.")
        if expires <= now:
            expired += 1
            continue
        row = doc.get("row", {})
        title = doc.get("channel_title")
        channel = row.get("channelId")
        if (set(row) != ROW_KEYS or row.get("$id") != "v" + identifier
                or not string_field(row.get("title"), 255) or not string_field(title, 255)
                or not isinstance(channel, str) or not CHANNEL.fullmatch(channel)
                or not string_field(row.get("category"), 32)):
            raise ValueError("Official video or channel row is missing required fields or has extra columns.")
        timestamp(row.get("publishedAt"))
        freshness = {"verifiedAt": stamp(verified), "expiresAt": stamp(expires)}
        videos.append({**row, **freshness})
        record = {"$id": channel, "title": title, "refreshedAt": stamp(verified), **freshness}
        previous = channels.get(channel)
        if previous is None or previous["verifiedAt"] < record["verifiedAt"]:
            channels[channel] = record
        elif previous["verifiedAt"] == record["verifiedAt"] and previous != record:
            raise ValueError("Conflicting official channel metadata at the same verification timestamp.")
    return {TABLES[0]: [channels[k] for k in sorted(channels)],
            TABLES[1]: sorted(videos, key=lambda row: row["$id"])}, expired


def destination(project, endorse, endpoint, apply, configured):
    if not PROJECT.fullmatch(project) or project.casefold() == PRODUCTION:
        raise ValueError("The production project is prohibited; choose a different staging project.")
    if endpoint not in ENDPOINTS:
        raise ValueError("Unsupported Appwrite Cloud staging endpoint.")
    if apply and not (project == endorse == configured):
        raise ValueError("Writes require the exact --confirm-staging-project and VIDEOBROWSER_STAGING_PROJECT.")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class StagingAppwrite:
    def __init__(self, project, endpoint, key):
        if not PROJECT.fullmatch(project) or project.casefold() == PRODUCTION or endpoint not in ENDPOINTS or not key:
            raise ValueError("Invalid Appwrite staging destination.")
        self.base = endpoint + f"/tablesdb/{DATABASE}/tables/"
        self.headers = {"Content-Type": "application/json", "X-Appwrite-Project": project, "X-Appwrite-Key": key}
        self.opener = urllib.request.build_opener(NoRedirect)

    def put(self, table, batch):
        if table not in TABLES or not 1 <= len(batch) <= BATCH:
            raise ValueError("Invalid staging batch.")
        request = urllib.request.Request(self.base + table + "/rows", data=json.dumps({"rows": batch}).encode(),
                                        headers=self.headers, method="PUT")
        try:
            with self.opener.open(request, timeout=30) as response:
                out = response.read(MAX_INPUT + 1)
        except urllib.error.HTTPError as error:
            error.close()
            raise RuntimeError(f"Appwrite rejected the staging batch (HTTP {error.code}).") from None
        if len(out) > MAX_INPUT:
            raise RuntimeError("Appwrite returned an unexpectedly large response; stop before retrying.")
        return json.loads(out).get("rows", [])


def upload(plan, put, now):
    # No automatic retries. If a batch's outcome is unknown, check staging first.
    checked = {table: 0 for table in TABLES}
    for table in TABLES:
        rows = plan[table]
        for offset in range(0, len(rows), BATCH):
            batch = rows[offset:offset + BATCH]
            current = now()
            if any(timestamp(row["expiresAt"]) <= current for row in batch):
                raise ValueError("Planned batch expired before upload; refresh the pilot metadata.")
            result = put(table, batch)
            expected = {row["$id"]: row for row in batch}
            returned = {row.get("$id"): row for row in result}
            if len(result) != len(batch) or set(expected) != set(returned):
                raise RuntimeError("Appwrite did not confirm every row in the staging batch.")
            for rid, row in expected.items():
                if any(timestamp(returned[rid].get(k)) != timestamp(row[k]) for k in ("verifiedAt", "expiresAt")):
                    raise RuntimeError("Appwrite did not confirm staging metadata retention fields.")
            checked[table] += len(batch)
    return checked


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("references", type=Path)
    parser.add_argument("metadata", type=Path)
    parser.add_argument("--staging-project", required=True)
    parser.add_argument("--confirm-staging-project", help="Repeat the independently configured project ID for writes.")
    parser.add_argument("--endpoint", choices=ENDPOINTS, default=ENDPOINTS[0])
    parser.add_argument("--apply", action="store_true", help="Explicitly write to the configured staging project.")
    args = parser.parse_args()
    clock = lambda: datetime.now(timezone.utc)
    try:
        destination(args.staging_project, args.confirm_staging_project, args.endpoint, args.apply,
                    os.environ.get("VIDEOBROWSER_STAGING_PROJECT"))
        if args.references.resolve() == args.metadata.resolve():
            raise ValueError("References and official metadata must be separate input files.")
        plan, expired = build_plan(read_rows(args.references), read_rows(args.metadata), clock())
        summary = {"mode": "apply" if args.apply else "dry-run", "project": args.staging_project,
                   "eligible_channels": len(plan[TABLES[0]]), "eligible_videos": len(plan[TABLES[1]]),
                   "expired_skipped": expired}
        if args.apply:
            key = os.environ.get("VIDEOBROWSER_STAGING_APPWRITE_KEY")
            if not key:
                raise ValueError("Staging requires VIDEOBROWSER_STAGING_APPWRITE_KEY.")
            appwrite = StagingAppwrite(args.staging_project, args.endpoint, key)
            summary["verified_upserts"] = upload(plan, appwrite.put, clock)
        print(json.dumps(summary, sort_keys=True))
    except RuntimeError as err:
        # Only internal RuntimeErrors are expected here, with no request/body/credentials.
        parser.exit(1, f"Staging stopped: {err}\n")
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as err:
        parser.exit(1, f"Staging stopped: {type(err).__name__}. Check staging controls, artifact fields, access and expiry.\n")


if __name__ == "__main__":
    main()
