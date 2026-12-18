"""Offline-only checks for the reviewed-QID pilot."""
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from plan_wikidata_catalog import available_in_de, hydrate, references

A, B = "a" * 11, "b" * 11
GUID = "12345678-1234-1234-1234-123456789abc"
NOW = datetime(2026, 12, 18, tzinfo=timezone.utc)


def claim(qid, video, rank="normal", property="P1651"):
    return {"id": qid + "$" + GUID, "rank": rank, "mainsnak":
            {"snaktype": "value", "property": property, "datavalue": {"type": "string", "value": video}}}


def source():
    return {"entities": {
        "Q1": {"id": "Q1", "lastrevid": 101, "claims": {"P1651": [
            claim("Q1", A), claim("Q1", "nope"), claim("Q1", "c" * 11, "deprecated"),
        ]}},
        "Q2": {"id": "Q2", "lastrevid": 102, "claims": {"P1651": [
            claim("Q2", B, "preferred"), claim("Q2", A),
            claim("Q2", "d" * 11, property="P2397"),
        ]}},
    }}


class PilotTests(unittest.TestCase):
    def test_candidate_provenance_cap_and_dedup(self):
        rows = references(source(), ["Q1", "Q2"], 1)
        self.assertEqual([x["video_id"] for x in rows], [A])
        self.assertEqual([(x["item"], x["revision"]) for x in rows[0]["evidence"]],
                         [("Q1", 101), ("Q2", 102)])
        self.assertTrue(all(x["property"] == "P1651" and "oldid=" in x["url"]
                            for x in rows[0]["evidence"]))

    def test_preserves_rank_and_qualifiers_as_provenance(self):
        payload = source()
        first = payload["entities"]["Q1"]["claims"]["P1651"][0]
        first["rank"] = "preferred"
        channel = "UC" + "C" * 22

        def qualifier(prop, type_name, value, snaktype="value"):
            return {"property": prop, "snaktype": snaktype,
                    "datavalue": {"type": type_name, "value": value}}

        role = qualifier("P3831", "wikibase-entityid", {"id": "Q3"})
        first["qualifiers"] = {
            "P3831": [role, role],
            "P407": [qualifier("P407", "wikibase-entityid", {"id": "Q4"}),
                     qualifier("P407", "wikibase-entityid", {"id": "Q5"}, "novalue")],
            "P2397": [qualifier("P2397", "string", channel), qualifier("P2397", "string", "invalid")],
            "P123": [qualifier("P123", "string", "do not copy")],
        }
        row = references(payload, ["Q1"], 250)[0]
        self.assertNotIn("qualifiers", row)
        self.assertEqual(row["evidence"][0]["rank"], "preferred")
        self.assertEqual(row["evidence"][0]["qualifiers"],
                         {"P3831": ["Q3"], "P407": ["Q4"], "P2397": [channel]})

    def test_de_region_lists_distinguish_absent_empty_and_blocked(self):
        self.assertTrue(available_in_de({}))
        self.assertTrue(available_in_de({"contentDetails": {}}))
        for restriction, want in (({}, True), ({"allowed": []}, False), ({"blocked": []}, True),
                                  ({"allowed": ["DE"]}, True), ({"allowed": ["US"]}, False),
                                  ({"blocked": ["DE"]}, False), ({"blocked": ["US"]}, True),
                                  ({"allowed": ["DE"], "blocked": ["DE"]}, False),
                                  ({"blocked": "DE"}, False), (None, False)):
            with self.subTest(restriction=restriction):
                self.assertEqual(available_in_de({"contentDetails": {"regionRestriction": restriction}}), want)

    def test_missing_entity_stops_instead_of_silently_substituting(self):
        with self.assertRaises(ValueError):
            references(source(), ["Q3"], 1)

    def test_metadata_hydration_obeys_budget_and_is_not_cc0(self):
        calls = []

        def api(endpoint, **params):
            calls.append((endpoint, params["id"]))
            self.assertIn("contentDetails", params["part"])
            self.assertIn("contentDetails(regionRestriction)", params["fields"])
            base = {"snippet": {"title": "Video", "channelId": "UC" + "A" * 22, "publishedAt": "2026-01-01",
                                "categoryId": "28"},
                    "status": {"privacyStatus": "public", "embeddable": True}}
            return {"items": [{"id": A, **base}, {"id": B, **base,
                                                  "status": {"privacyStatus": "private", "embeddable": False}}]}
        rows = references(source(), ["Q1", "Q2"], 250)
        with self.assertRaises(ValueError):
            hydrate(rows, api, 0, NOW, {})
        self.assertEqual(calls, [])
        docs = hydrate(rows, api, 1, NOW, {"28": "Science"})
        self.assertEqual(calls, [("videos", A + "," + B)])
        self.assertEqual(len(docs), 1)
        self.assertEqual(docs[0]["row"]["category"], "Science")
        self.assertEqual(docs[0]["source"], "youtube-data-api")
        self.assertEqual(docs[0]["region"], "DE")
        self.assertNotIn("license", docs[0])
        self.assertEqual(docs[0]["metadata_expires_at"], "2027-01-16T00:00:00+00:00")

    def test_cli_works_without_keys_and_no_network(self):
        script = Path(__file__).with_name("plan_wikidata_catalog.py")
        with tempfile.TemporaryDirectory() as tmp:
            snapshot = Path(tmp) / "snapshot.json"
            snapshot.write_text(json.dumps(source()))
            out = Path(tmp) / "references.json"
            plan = subprocess.run([sys.executable, str(script), "Q1", "Q2"], check=True,
                                  capture_output=True, text=True)
            self.assertFalse(json.loads(plan.stdout)["network"])
            run = subprocess.run([sys.executable, str(script), "Q1", "Q2", "--snapshot", str(snapshot),
                                  "--references-out", str(out)], check=True, capture_output=True, text=True)
            self.assertEqual(json.loads(run.stdout)["references"], 2)
            self.assertEqual(len(json.loads(out.read_text())), 2)
            retry = subprocess.run(run.args, capture_output=True, text=True)
            self.assertNotEqual(retry.returncode, 0)


if __name__ == "__main__":
    unittest.main()
