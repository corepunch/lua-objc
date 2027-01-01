import argparse
import csv
import io
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import urllib.parse
import urllib.request


ROOT = Path(__file__).resolve().parents[2]
SOURCE = "https://raw.githubusercontent.com/rsrishav/youtube_trending_data/a8605a6db90fa0dc1842aa71eaa1762f2be7483e/"
PROJECT = "6b1aac3600236f2fda21"
ENDPOINT = "https://fra.cloud.appwrite.io/v1"
CATEGORIES = json.loads((ROOT / "apps/youtube/backend/categories.json").read_text())
LIMIT = 1000


def credentials():
    values = dict(os.environ)
    for line in (ROOT / ".env").read_text().splitlines():
        key, separator, value = line.removeprefix("export ").partition("=")
        if separator and key.strip() in {"APPWRITE_API_KEY", "YOUTUBE_API_KEY"}:
            parts = shlex.split(value, comments=True)
            if len(parts) == 1:
                # The shell's Appwrite key may belong to another project.
                if key.strip() == "APPWRITE_API_KEY":
                    values[key.strip()] = parts[0]
                else:
                    values.setdefault(key.strip(), parts[0])
    if not values.get("YOUTUBE_API_KEY"):
        bundled = ROOT / "build/local/youtube/unsigned/VideoBrowser.app/Contents/Resources/youtube-api-key"
        values["YOUTUBE_API_KEY"] = bundled.read_text().strip()
    if not values.get("APPWRITE_API_KEY") or not values.get("YOUTUBE_API_KEY"):
        raise ValueError("The Appwrite deployment key and YouTube API key are required.")
    return values


def youtube(key, resource, parameters):
    query = urllib.parse.urlencode(parameters)
    request = urllib.request.Request("https://www.googleapis.com/youtube/v3/" + resource + "?" + query,
                                     headers={"X-Goog-Api-Key": key})
    with urllib.request.urlopen(request, timeout=40) as response:
        data = json.load(response)
    if not isinstance(data.get("items"), list):
        raise ValueError("YouTube returned an unreadable metadata response.")
    return data["items"]


def select_videos(rows, hydrate, limit=LIMIT):
    selected, seen, counts, pending = [], set(), {}, []
    unavailable = 0

    def batch():
        nonlocal unavailable
        items = hydrate(pending)
        unavailable += len(pending) - len(items)
        for item in items:
            snippet = item.get("snippet", {})
            channel = snippet.get("channelId")
            if not isinstance(channel, str) or not re.fullmatch(r"UC[\w-]{22}", channel):
                raise ValueError("YouTube returned an invalid channel ID.")
            if item.get("id") not in pending or not snippet.get("title") or not snippet.get("publishedAt"):
                raise ValueError("YouTube returned incomplete video metadata.")
            if counts.get(channel, 0) >= 10:
                continue
            counts[channel] = counts.get(channel, 0) + 1
            selected.append(item)
            if len(selected) == limit:
                break
        pending.clear()

    for row in rows:
        identifier = row.get("video_id", "")
        if not re.fullmatch(r"[\w-]{11}", identifier) or identifier in seen:
            continue
        seen.add(identifier)
        pending.append(identifier)
        if len(pending) == 50:
            batch()
            if len(selected) == limit:
                break
    if len(selected) < limit and pending:
        batch()
    if len(selected) != limit:
        raise ValueError(f"The dataset yielded only {len(selected)} available, diversified videos; expected {limit}.")
    return selected, unavailable


def video_record(item):
    snippet = item["snippet"]
    return {"$id": "v" + item["id"], "title": snippet["title"], "channelId": snippet["channelId"],
            "category": CATEGORIES.get(snippet["categoryId"], "Other"), "publishedAt": snippet["publishedAt"]}


class Appwrite:
    def __init__(self, home, values):
        self.cli = shutil.which("appwrite")
        if not self.cli:
            raise ValueError("Install the Appwrite CLI before uploading the catalog.")
        self.values = values
        self.environment = {**os.environ, "HOME": home, "NO_COLOR": "1"}
        config = Path(home) / ".appwrite"
        config.mkdir(mode=0o700)
        preferences = config / "prefs.json"
        preferences.write_text(json.dumps({"current": "video-browser-import", "video-browser-import": {
            "endpoint": ENDPOINT, "project": PROJECT, "key": values["APPWRITE_API_KEY"]}}))
        preferences.chmod(0o600)

    def run(self, *arguments):
        result = subprocess.run([self.cli, "--raw", *arguments], env=self.environment, cwd=ROOT / "build",
                                capture_output=True, text=True, timeout=180)
        if result.returncode:
            output = result.stderr + result.stdout
            for name in ("APPWRITE_API_KEY", "YOUTUBE_API_KEY"):
                output = output.replace(self.values[name], "[redacted]")
            raise RuntimeError(output.strip())
        return json.loads(result.stdout)

    def upload(self, table, rows):
        for offset in range(0, len(rows), 100):
            self.run("tables-db", "upsert-rows", "--database-id", "video-browser", "--table-id", table,
                     "--rows", *(json.dumps(row, ensure_ascii=True) for row in rows[offset:offset + 100]))
            print(f"Uploaded {min(offset + 100, len(rows))}/{len(rows)} {table} rows.", flush=True)


def main():
    from datetime import datetime, timezone
    parser = argparse.ArgumentParser(description="Import exactly 1,000 CC0 dataset candidates after YouTube verification.")
    parser.add_argument("--dry-run", action="store_true", help="Prepare and verify the seed without uploading it.")
    args = parser.parse_args()
    values = credentials()
    with urllib.request.urlopen(SOURCE + "dataset-metadata.json", timeout=40) as response:
        metadata = json.load(response)
    if metadata.get("licenses") != [{"name": "CC0-1.0"}]:
        raise ValueError("The publisher's dataset license is not the expected CC0 license.")
    with urllib.request.urlopen(SOURCE + "US_youtube_trending_data.csv", timeout=40) as response:
        rows = csv.DictReader(io.TextIOWrapper(response, encoding="utf-8-sig"))
        items, unavailable = select_videos(rows, lambda ids: youtube(values["YOUTUBE_API_KEY"], "videos", {
            "part": "snippet", "id": ",".join(ids),
            "fields": "items(id,snippet(title,channelId,publishedAt,categoryId))"}))
    channel_ids = sorted({item["snippet"]["channelId"] for item in items})
    channels = []
    for offset in range(0, len(channel_ids), 50):
        channels.extend(youtube(values["YOUTUBE_API_KEY"], "channels", {
            "part": "snippet", "id": ",".join(channel_ids[offset:offset + 50]),
            "fields": "items(id,snippet(title,thumbnails))"}))
    if {channel["id"] for channel in channels} != set(channel_ids):
        raise ValueError("YouTube did not return every seed channel; no upload was started.")
    refreshed = datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
    videos = [video_record(item) for item in items]
    channel_rows = []
    for channel in channels:
        thumbnails = channel["snippet"].get("thumbnails", {})
        channel_rows.append({"$id": channel["id"], "title": channel["snippet"]["title"],
                             "thumbnail": thumbnails.get("medium", thumbnails.get("default", {})).get("url"),
                             "refreshedAt": refreshed})
    output = ROOT / "build/youtube-catalog-seed.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps({"source": SOURCE, "license": "CC0-1.0", "channels": channel_rows, "videos": videos}))
    print(f"Verified {len(videos)} videos from {len(channels)} channels; skipped {unavailable} unavailable IDs.", flush=True)
    if not args.dry_run:
        with tempfile.TemporaryDirectory(prefix="video-browser-import-") as home:
            cli = Appwrite(home, values)
            cli.upload("catalog-channels", channel_rows)
            cli.upload("catalog-videos", videos)
            for table, rows in (("catalog-channels", channel_rows), ("catalog-videos", videos)):
                for offset in range(0, len(rows), 100):
                    query = json.dumps({"method": "equal", "attribute": "$id",
                                        "values": [row["$id"] for row in rows[offset:offset + 100]]})
                    result = cli.run("tables-db", "list-rows", "--database-id", "video-browser", "--table-id", table,
                                     "--queries", query, json.dumps({"method": "limit", "values": [100]}))
                    if {row["$id"] for row in result["rows"]} != {row["$id"] for row in rows[offset:offset + 100]}:
                        raise RuntimeError("The live catalog does not contain every uploaded seed row.")
        print("All 1,000 uploaded videos and their channels were verified in Appwrite.", flush=True)


if __name__ == "__main__":
    main()
