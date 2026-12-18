"""Generate a bounded, provenance-checked YouTube seed. Never writes to Appwrite."""
import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import urllib.error
import urllib.parse
import urllib.request
from zoneinfo import ZoneInfo

CHANNEL = re.compile(r"UC[A-Za-z0-9_-]{22}\Z")
VIDEO = re.compile(r"[A-Za-z0-9_-]{11}\Z")
PACIFIC = ZoneInfo("America/Los_Angeles")
TTL = timedelta(days=29)
KINDS = {"creator-submitted", "editor-selected"}
CATEGORIES = Path(__file__).resolve().parents[2] / "apps/youtube/backend/categories.json"


def manifest(path):
    entries = json.loads(path.read_text())
    if not isinstance(entries, list) or not entries:
        raise ValueError("Provide a nonempty array of approved channel references.")
    result = {}
    for entry in entries:
        if not isinstance(entry, dict):
            raise ValueError("Channel references must be objects.")
        channel, kind, evidence = (entry.get(field) for field in ("channel_id", "source", "evidence"))
        if (not isinstance(channel, str) or not CHANNEL.fullmatch(channel)
                or not isinstance(kind, str) or kind not in KINDS or not isinstance(evidence, str) or not evidence.strip()):
            raise ValueError("Require a canonical channel ID, approved source kind, and provenance evidence.")
        if channel in result:
            raise ValueError("Duplicate channel ID in approved manifest.")
        result[channel] = {"source": kind, "evidence": evidence}
    return result


def stamp(now):
    return now.astimezone(timezone.utc).isoformat(timespec="seconds")


def connect(path):
    db = sqlite3.connect(path)
    db.executescript("""
        CREATE TABLE IF NOT EXISTS progress (
            channel TEXT PRIMARY KEY, token TEXT, touched TEXT NOT NULL, done INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS videos (
            id TEXT PRIMARY KEY, channel TEXT NOT NULL, checked TEXT NOT NULL, payload TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS channels (
            id TEXT PRIMARY KEY, checked TEXT NOT NULL, payload TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS quota (
            day TEXT PRIMARY KEY, calls INTEGER NOT NULL);
    """)
    return db


class Budget:
    def __init__(self, db, day, maximum):
        self.db, self.day, self.maximum = db, day, maximum

    def available(self):
        used = self.db.execute("SELECT calls FROM quota WHERE day=?", (self.day,)).fetchone()
        return self.maximum - (used[0] if used else 0)

    def spend(self):
        # Commit before the call; failures and restarts do not refill quota.
        with self.db:
            changed = self.db.execute("""
                INSERT INTO quota VALUES (?,1)
                ON CONFLICT(day) DO UPDATE SET calls=calls+1 WHERE calls < ?
            """, (self.day, self.maximum))
            if changed.rowcount != 1:
                raise RuntimeError("The configured daily API budget is exhausted.")


class YouTubeAPIError(RuntimeError):
    def __init__(self, status, reasons):
        super().__init__(f"YouTube API request failed (HTTP {status}).")
        self.status = status
        self.reasons = frozenset(reasons)


class OfficialAPI:
    def __init__(self, key):
        self.key = key

    def __call__(self, resource, **parameters):
        url = "https://www.googleapis.com/youtube/v3/" + resource + "?" + urllib.parse.urlencode(parameters)
        req = urllib.request.Request(url, headers={"X-Goog-Api-Key": self.key})
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                body = json.load(resp)
        except urllib.error.HTTPError as error:
            reasons = []
            try:
                payload = json.loads(error.read(65536))
                reasons = [entry["reason"] for entry in payload["error"]["errors"]
                           if isinstance(entry.get("reason"), str)]
            except (ValueError, KeyError, TypeError, AttributeError):
                pass
            finally:
                error.close()
            raise YouTubeAPIError(error.code, reasons) from None
        if not isinstance(body.get("items"), list):
            raise ValueError("YouTube returned an invalid list response.")
        return body


def collect(db, allowed, api, now, budget_max, page_max, categories):
    budget = Budget(db, now.astimezone(PACIFIC).date().isoformat(), budget_max)
    cutoff = stamp(now - TTL)
    checked = stamp(now)
    with db:
        db.execute("DELETE FROM videos WHERE checked <= ?", (cutoff,))
        db.execute("DELETE FROM channels WHERE checked <= ?", (cutoff,))
        db.execute("DELETE FROM progress WHERE touched <= ?", (cutoff,))
    state = {c: (t, touched, done) for c, t, touched, done in db.execute("SELECT * FROM progress")}
    order = sorted(allowed, key=lambda c: (state.get(c, (None, "", False))[1], c))
    attempts, pages, accepted, unavailable = 0, 0, 0, 0
    cursor_resets = deferred_playlists = 0

    def request(resource, **params):
        budget.spend()
        return api(resource, **params)

    for channel in order:
        if attempts >= page_max or budget.available() < 3:
            break
        token, touched, done = state.get(channel, (None, "", False))
        if done and datetime.fromisoformat(touched).astimezone(PACIFIC).date().isoformat() == budget.day:
            continue
        attempts += 1
        info = request("channels", part="snippet,contentDetails", id=channel,
                       fields="items(id,snippet(title,thumbnails),contentDetails(relatedPlaylists(uploads)))")["items"]
        if not info or info[0].get("id") != channel:
            unavailable += 1
            with db:
                db.execute("DELETE FROM videos WHERE channel=?", (channel,))
                db.execute("DELETE FROM channels WHERE id=?", (channel,))
                db.execute("REPLACE INTO progress VALUES (?,?,?,?)", (channel, None, checked, True))
            continue
        channel_info = info[0]
        uploads = channel_info["contentDetails"]["relatedPlaylists"]["uploads"]
        options = dict(part="contentDetails", playlistId=uploads, maxResults=50,
                       fields="nextPageToken,items(contentDetails(videoId))")
        if token:
            options["pageToken"] = token
        try:
            page = request("playlistItems", **options)
        except YouTubeAPIError as error:
            invalid_token = token and error.status == 400 and error.reasons == {"invalidPageToken"}
            inaccessible = (error.status == 403 and error.reasons == {"playlistItemsNotAccessible"}
                            or error.status == 404 and error.reasons == {"playlistNotFound"})
            if not (invalid_token or inaccessible):
                raise
            with db:
                db.execute("REPLACE INTO progress VALUES (?,?,?,?)", (channel, None, checked, True))
            cursor_resets += int(bool(invalid_token))
            deferred_playlists += int(inaccessible)
            continue
        ids = list(dict.fromkeys(i["contentDetails"]["videoId"] for i in page["items"]
                                 if VIDEO.fullmatch(i.get("contentDetails", {}).get("videoId", ""))))
        videos = request("videos", part="snippet,status", id=",".join(ids),
                         fields="items(id,snippet(title,channelId,categoryId,publishedAt),status(privacyStatus,embeddable))")["items"] if ids else []
        eligible = {}
        for item in videos:
            identifier, snippet, status = item.get("id"), item.get("snippet", {}), item.get("status", {})
            if (identifier in ids and snippet.get("channelId") == channel and snippet.get("title")
                    and snippet.get("publishedAt") and status.get("privacyStatus") == "public"
                    and status.get("embeddable") is True):
                eligible[identifier] = {
                    "$id": "v" + identifier, "title": snippet["title"], "channelId": channel,
                    "category": categories.get(snippet.get("categoryId"), "Other"),
                    "publishedAt": snippet["publishedAt"],
                }
        snippet = channel_info["snippet"]
        thumbnails = snippet.get("thumbnails", {})
        channel_row = {"$id": channel, "title": snippet["title"],
                       "thumbnail": thumbnails.get("medium", thumbnails.get("default", {})).get("url"),
                       "refreshedAt": checked}
        with db:
            db.execute("REPLACE INTO channels VALUES (?,?,?)", (channel, checked, json.dumps(channel_row)))
            for identifier in ids:
                if identifier in eligible:
                    db.execute("REPLACE INTO videos VALUES (?,?,?,?)",
                               (identifier, channel, checked, json.dumps(eligible[identifier])))
                else:
                    db.execute("DELETE FROM videos WHERE id=? AND channel=?", (identifier, channel))
            next_token = page.get("nextPageToken")
            db.execute("REPLACE INTO progress VALUES (?,?,?,?)", (channel, next_token, checked, not next_token))
        pages += 1
        accepted += len(eligible)
        unavailable += len(ids) - len(eligible)
    return {"playlist_pages": pages, "eligible_seen": accepted, "unavailable_seen": unavailable,
            "cursor_resets": cursor_resets, "deferred_playlists": deferred_playlists,
            "daily_calls_remaining": max(0, budget.available())}


def export(db, path, allowed, now):
    cutoff = stamp(now - TTL)
    fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        for table, query in (
            ("catalog-channels", "SELECT id,checked,payload FROM channels WHERE checked>? ORDER BY id"),
            ("catalog-videos", "SELECT channel,checked,payload FROM videos WHERE checked>? ORDER BY id"),
        ):
            for channel, checked, data in db.execute(query, (cutoff,)):
                if channel not in allowed:
                    continue
                expires = datetime.fromisoformat(checked) + TTL
                out.write(json.dumps({"table": table, "row": json.loads(data),
                                      "metadata_expires_at": stamp(expires),
                                      "provenance": allowed[channel]}, ensure_ascii=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--collect", action="store_true", help="Explicitly query YouTube; never uploads.")
    parser.add_argument("--state", type=Path)
    parser.add_argument("--output", type=Path, help="Optional new JSONL output; never overwrite.")
    parser.add_argument("--daily-calls", type=int, default=30)
    parser.add_argument("--pages", type=int, default=10)
    args = parser.parse_args()
    if not 3 <= args.daily_calls <= 10000 or not 1 <= args.pages <= 1000:
        parser.error("Use 3–10,000 daily calls and 1–1,000 pages; reserve quota for other application traffic.")
    try:
        approved = manifest(args.manifest)
        summary = {"approved_channels": len(approved),
                   "manifest_sha256": hashlib.sha256(args.manifest.read_bytes()).hexdigest(),
                   "maximum_calls_this_run": min(args.daily_calls, args.pages * 3),
                   "maximum_video_ids_this_run": 50 * args.pages,
                   "writes_appwrite": False}
        if args.collect:
            key = os.environ.get("YOUTUBE_API_KEY")
            if not key or not args.state:
                parser.error("--collect requires --state and a YouTube API key in the environment.")
            if args.output and args.output.exists():
                parser.error("--output already exists; no API calls were made.")
            categories = json.loads(CATEGORIES.read_text())
            now = datetime.now(timezone.utc)
            with connect(args.state) as db:
                summary.update(collect(db, approved, OfficialAPI(key), now, args.daily_calls, args.pages, categories))
                if args.output:
                    export(db, args.output, approved, now)
        elif args.state or args.output:
            parser.error("--state and --output require --collect. The default makes no API calls and writes nothing.")
        print(json.dumps(summary, sort_keys=True))
    except (ValueError, KeyError, OSError, sqlite3.Error, RuntimeError) as exc:
        # Never print an upstream response body or key.
        parser.exit(1, f"Catalog planning stopped: {type(exc).__name__}. Check manifest, state and API access.\n")


if __name__ == "__main__":
    main()
