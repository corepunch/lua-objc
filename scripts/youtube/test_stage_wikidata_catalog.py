"""Offline-only checks for the staging uploader."""
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from plan_official_catalog import stamp
from plan_wikidata_catalog import references
from stage_wikidata_catalog import (BATCH, ENDPOINTS, PRODUCTION, TABLES,
                                    StagingAppwrite, build_plan, destination, upload)
from test_plan_wikidata_catalog import A, B, source

NOW = datetime(2026, 12, 18, 12, tzinfo=timezone.utc)
CHANNEL = "UC" + "A" * 22


def doc(identifier=A, verified=NOW - timedelta(days=1), expires=NOW + timedelta(days=1)):
    return {"video_id": identifier, "source": "youtube-data-api", "region": "DE",
            "verified_at": stamp(verified), "metadata_expires_at": stamp(expires),
            "row": {"$id": "v" + identifier, "title": "Official video", "channelId": CHANNEL,
                    "category": "Science", "publishedAt": "2026-01-01T00:00:00Z"},
            "channel_title": "Official channel"}


class StagingTests(unittest.TestCase):
    def setUp(self):
        self.refs = references(source(), ["Q1", "Q2"], 2)

    def test_require_exact_non_production_stage_in_all_paths(self):
        for project in (PRODUCTION, PRODUCTION.upper()):
            for apply in (True, False):
                with self.assertRaises(ValueError):
                    destination(project, project, ENDPOINTS[0], apply, project)
            with self.assertRaises(ValueError):
                StagingAppwrite(project, ENDPOINTS[0], "not a real key")
        with self.assertRaises(ValueError):
            destination("stage", "different", ENDPOINTS[0], True, "stage")
        with self.assertRaises(ValueError):
            destination("stage", "stage", "https://not-appwrite.example/v1", True, "stage")
        destination("stage", "stage", ENDPOINTS[0], True, "stage")

    def test_only_approved_schema_and_metadata_leaves_the_artifact(self):
        plan, skipped = build_plan(self.refs, [doc(), doc(B)], NOW)
        self.assertEqual(skipped, 0)
        self.assertEqual(len(plan[TABLES[0]]), 1)
        self.assertEqual(len(plan[TABLES[1]]), 2)
        channel = plan[TABLES[0]][0]
        self.assertEqual(channel["title"], "Official channel")
        self.assertEqual(channel["refreshedAt"], channel["verifiedAt"])
        for row in plan[TABLES[0]] + plan[TABLES[1]]:
            self.assertEqual(row["expiresAt"], doc()["metadata_expires_at"])
            self.assertNotIn("source", row)
            self.assertNotIn("license", row)
            self.assertNotIn("evidence", row)
            self.assertNotIn("thumbnail", row)

    def test_rejects_unknown_region_synthetic_titles_and_extra_fields(self):
        entries = [
            {**doc(), "region": "US"}, {**doc(), "channel_title": ""},
            {**doc(), "row": {**doc()["row"], "license": "cc0"}}, doc("q" * 11),
            doc(expires=NOW + timedelta(days=35)), doc(verified=NOW + timedelta(seconds=1)),
        ]
        for entry in entries:
            with self.subTest(entry=entry), self.assertRaises(ValueError):
                build_plan(self.refs, [entry], NOW)

    def test_no_expired_row_written_and_expiry_rechecked_per_batch(self):
        plan, skipped = build_plan(self.refs, [doc(expires=NOW)], NOW)
        self.assertEqual(skipped, 1)
        self.assertFalse(any(plan.values()))
        plan, _ = build_plan(self.refs, [doc()], NOW)
        with self.assertRaises(ValueError):
            upload(plan, lambda *_: self.fail("expired batch was sent"), lambda: NOW + timedelta(days=1))

    def test_bounded_idempotent_upsert_and_readback(self):
        plan, _ = build_plan(self.refs, [doc()], NOW)
        body = plan[TABLES[1]][0]
        plan[TABLES[1]] = [{**body, "$id": "v" + str(i)} for i in range(BATCH + 1)]
        saved, sizes = {}, []
        def put(table, rows):
            sizes.append(len(rows))
            for row in rows:
                saved[(table, row["$id"])] = row
            return rows

        for _ in range(2):
            self.assertEqual(upload(plan, put, lambda: NOW), {TABLES[0]: 1, TABLES[1]: BATCH + 1})
        self.assertEqual(sizes, [1, BATCH, 1, 1, BATCH, 1])
        self.assertEqual(len(saved), BATCH + 2)
        with self.assertRaises(RuntimeError):
            upload(plan, lambda *_: [], lambda: NOW)

    def test_cli_default_is_dry_run_without_staging_credentials(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            (directory / "refs.json").write_text(json.dumps(self.refs))
            # Generate expiry relative to the test process time.
            now = datetime.now(timezone.utc)
            (directory / "metadata.json").write_text(json.dumps([doc(
                verified=now - timedelta(minutes=5), expires=now + timedelta(days=1))]))
            script = Path(__file__).with_name("stage_wikidata_catalog.py")
            args = [sys.executable, str(script), str(directory / "refs.json"), str(directory / "metadata.json"),
                    "--staging-project", "offline-pilot"]
            out = subprocess.run(args, check=True, capture_output=True, text=True)
            self.assertEqual(json.loads(out.stdout)["mode"], "dry-run")
            self.assertEqual(json.loads(out.stdout)["eligible_videos"], 1)
            blocked = subprocess.run(args + ["--apply"], capture_output=True, text=True)
            self.assertNotEqual(blocked.returncode, 0)


if __name__ == "__main__":
    unittest.main()
