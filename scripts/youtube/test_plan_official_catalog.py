from contextlib import closing
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from plan_official_catalog import TTL, YouTubeAPIError, collect, connect, export, manifest, stamp

CHANNEL = "UC" + "A" * 22
OTHER = "UC" + "B" * 22
FIRST, PRIVATE, SECOND = "a" * 11, "b" * 11, "c" * 11
NOW = datetime(2026, 12, 18, 12, tzinfo=timezone.utc)
SOURCES = {CHANNEL: {"source": "editor-selected", "evidence": "Editor verified the channel URL."}}


class API:
    def __init__(self):
        self.calls = []
        self.failure = None

    def __call__(self, resource, **params):
        self.calls.append((resource, params))
        if resource == self.failure:
            raise OSError("offline")
        if resource == "channels":
            return {"items": [{"id": CHANNEL, "snippet": {"title": "Channel"}, "contentDetails":
                              {"relatedPlaylists": {"uploads": "official-playlist"}}}]}
        if resource == "playlistItems":
            if params.get("pageToken") == "next":
                return {"items": [{"contentDetails": {"videoId": SECOND}}]}
            return {"nextPageToken": "next", "items": [
                {"contentDetails": {"videoId": id}} for id in (FIRST, FIRST, PRIVATE)
            ]}
        return {"items": [{"id": id, "snippet": {"title": id, "channelId": CHANNEL, "categoryId": "1",
                                              "publishedAt": "2026-01-01T00:00:00Z"},
                           "status": {"privacyStatus": "private" if id == PRIVATE else "public",
                                      "embeddable": True}} for id in params["id"].split(",")]}


class CatalogPlanTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.db = connect(self.root / "state.db")
        self.addCleanup(self.db.close)
        self.api = API()

    def collect(self, now=NOW, budget=3):
        return collect(self.db, SOURCES, self.api, now, budget, 1, {"1": "Film"})

    def test_cli_default_only_validates(self):
        src = self.root / "approved.json"
        src.write_text(json.dumps([{"channel_id": CHANNEL, **SOURCES[CHANNEL]}]))
        script = Path(__file__).with_name("plan_official_catalog.py")
        result = subprocess.run([sys.executable, str(script), str(src)], check=True,
                                capture_output=True, text=True)
        self.assertEqual(json.loads(result.stdout)["writes_appwrite"], False)
        self.assertFalse(self.api.calls)

    def test_manifest_rejects_scraped_and_duplicate_input(self):
        p = self.root / "bad.json"
        record = {"channel_id": CHANNEL, **SOURCES[CHANNEL]}
        for entries in [[{**record, "source": "scraped"}], [record, record]]:
            p.write_text(json.dumps(entries))
            with self.assertRaises(ValueError):
                manifest(p)

    def test_budget_resume_dedup_and_public_embeddable_only(self):
        self.assertEqual(self.collect()["eligible_seen"], 1)
        self.assertEqual(self.api.calls[1][1]["playlistId"], "official-playlist")
        self.assertEqual(self.api.calls[2][1]["id"], f"{FIRST},{PRIVATE}")
        self.assertEqual(self.collect()["playlist_pages"], 0)
        with closing(connect(self.root / "state.db")) as reopened:
            self.assertEqual(collect(reopened, SOURCES, self.api, NOW + timedelta(days=1), 3, 1,
                                     {"1": "Film"})["eligible_seen"], 1)
        self.assertEqual(self.api.calls[4][1]["pageToken"], "next")
        self.assertEqual(self.db.execute("SELECT id FROM videos ORDER BY id").fetchall(),
                         [(FIRST,), (SECOND,)])

    def test_failed_calls_count_without_committing_page(self):
        self.api.failure = "videos"
        with self.assertRaises(OSError):
            self.collect()
        self.assertEqual(self.db.execute("SELECT count(*) FROM progress").fetchone()[0], 0)
        self.assertEqual(self.collect()["daily_calls_remaining"], 0)

    def _two_channels(self, reason, status):
        old = stamp(NOW - timedelta(days=1))
        with self.db:
            self.db.execute("INSERT INTO progress VALUES (?,?,?,?)", (OTHER, "stale", old, False))
            self.db.execute("INSERT INTO progress VALUES (?,?,?,?)", (CHANNEL, None, stamp(NOW), False))
            self.db.execute("INSERT INTO videos VALUES (?,?,?,?)", (SECOND, OTHER, old, "{}"))
        allowed = {**SOURCES, OTHER: SOURCES[CHANNEL]}

        def api(resource, **params):
            if resource == "channels" and params.get("id") == OTHER:
                return {"items": [{"id": OTHER, "contentDetails":
                                  {"relatedPlaylists": {"uploads": "bad"}}}]}
            if resource == "playlistItems" and params.get("playlistId") == "bad":
                raise YouTubeAPIError(status, [reason])
            return self.api(resource, **params)

        return allowed, api

    def test_bad_cursor_or_playlist_does_not_starve_healthy_channel(self):
        for reason, status, key in (
            ("invalidPageToken", 400, "cursor_resets"),
            ("playlistItemsNotAccessible", 403, "deferred_playlists"),
            ("playlistNotFound", 404, "deferred_playlists"),
        ):
            with self.subTest(reason=reason):
                with self.db:
                    for table in ("progress", "videos", "quota"):
                        self.db.execute("DELETE FROM " + table)
                allowed, api = self._two_channels(reason, status)
                result = collect(self.db, allowed, api, NOW, 6, 2, {"1": "Film"})
                self.assertEqual((result[key], result["eligible_seen"], result["daily_calls_remaining"]), (1, 1, 1))
                self.assertEqual(self.db.execute("SELECT token,done FROM progress WHERE channel=?", (OTHER,)).fetchone(),
                                 (None, 1))
                self.assertEqual(self.db.execute("SELECT id FROM videos ORDER BY id").fetchall(), [(FIRST,), (SECOND,)])

    def test_project_quota_error_retains_cursor_and_stops(self):
        allowed, api = self._two_channels("quotaExceeded", 403)
        with self.assertRaises(YouTubeAPIError):
            collect(self.db, allowed, api, NOW, 6, 2, {})
        self.assertEqual(self.db.execute("SELECT token FROM progress WHERE channel=?", (OTHER,)).fetchone(), ("stale",))
        self.assertEqual(self.db.execute("SELECT calls FROM quota").fetchone(), (2,))
        self.assertFalse(self.api.calls)

    def test_expired_or_removed_provenance_never_exports(self):
        self.collect()
        out = self.root / "valid.jsonl"
        export(self.db, out, SOURCES, NOW)
        records = [json.loads(line) for line in out.read_text().splitlines()]
        self.assertEqual([r["table"] for r in records], ["catalog-channels", "catalog-videos"])
        self.assertEqual(records[1]["metadata_expires_at"], (NOW + TTL).isoformat())
        with self.assertRaises(FileExistsError):
            export(self.db, out, SOURCES, NOW)
        for sources, when in ((SOURCES, NOW + TTL), ({OTHER: SOURCES[CHANNEL]}, NOW)):
            out = self.root / (str(len(list(self.root.iterdir()))) + ".jsonl")
            export(self.db, out, sources, when)
            self.assertEqual(out.read_text(), "")


if __name__ == "__main__":
    unittest.main()
