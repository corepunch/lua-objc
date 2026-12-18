"""Plan a bounded Wikidata P1651 pilot. Does not write to Appwrite."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import urllib.parse
import urllib.request

from plan_official_catalog import CATEGORIES, CHANNEL, OfficialAPI, TTL, VIDEO, stamp

P1651 = "P1651"
LICENSE = "https://creativecommons.org/publicdomain/zero/1.0/"
QID = re.compile(r"Q[1-9][0-9]{0,15}\Z")
MAX_ITEMS = 50
MAX_VIDEOS = 500
MAX_RESPONSE = 12 * 1024 * 1024


def item_ids(values):
    if not values or len(values) > MAX_ITEMS or any(not QID.fullmatch(v) for v in values):
        raise ValueError(f"Supply 1–{MAX_ITEMS} reviewed Wikidata QIDs with no duplicates.")
    if len(set(values)) != len(values):
        raise ValueError("Duplicate Wikidata QID.")
    return values


def fetch_wikidata(ids, user_agent):
    params = urllib.parse.urlencode({"action": "wbgetentities", "ids": "|".join(ids),
                                    "props": "info|claims", "format": "json"})
    request = urllib.request.Request("https://www.wikidata.org/w/api.php?" + params,
                                    headers={"User-Agent": user_agent, "Accept": "application/json"})
    with urllib.request.urlopen(request, timeout=30) as resp:
        body = resp.read(MAX_RESPONSE + 1)
    if len(body) > MAX_RESPONSE:
        raise ValueError("Wikidata response exceeds the pilot bound; reduce the QID set.")
    return json.loads(body)


def statement_qualifiers(claim):
    """Keep only value snaks from the supported structured qualifier fields."""
    result = {}
    qualifiers = claim.get("qualifiers", {})
    if not isinstance(qualifiers, dict):
        return result
    for prop in ("P3831", "P407", "P2397"):
        values = []
        snaks = qualifiers.get(prop, [])
        if not isinstance(snaks, list):
            continue
        for snak in snaks:
            if not isinstance(snak, dict) or snak.get("property") != prop or snak.get("snaktype") != "value":
                continue
            data = snak.get("datavalue", {})
            if not isinstance(data, dict):
                continue
            value = data.get("value")
            if prop in {"P3831", "P407"}:
                if data.get("type") != "wikibase-entityid" or not isinstance(value, dict):
                    continue
                value = value.get("id")
                pattern = QID
            else:
                if data.get("type") != "string":
                    continue
                pattern = CHANNEL
            if isinstance(value, str) and pattern.fullmatch(value) and value not in values:
                values.append(value)
        if values:
            result[prop] = values
    return result


def references(payload, ids, cap):
    if not 1 <= cap <= MAX_VIDEOS or not isinstance(payload.get("entities"), dict):
        raise ValueError("Invalid Wikidata response or pilot size.")
    picked = {}
    for qid in ids:
        entity = payload["entities"].get(qid)
        if not isinstance(entity, dict) or "missing" in entity or entity.get("id") != qid:
            raise ValueError(f"Missing or redirected Wikidata entity {qid}; review its canonical ID.")
        revision = entity.get("lastrevid")
        if type(revision) is not int or revision <= 0:
            raise ValueError(f"Missing revision for {qid}.")
        for claim in entity.get("claims", {}).get(P1651, []):
            if claim.get("rank") not in {"normal", "preferred"}:
                continue
            guid = claim.get("id", "")
            snak = claim.get("mainsnak", {})
            data = snak.get("datavalue", {})
            identifier = data.get("value")
            if (not isinstance(guid, str) or not re.fullmatch(qid + r"\$[0-9A-Fa-f-]{36}", guid)
                    or snak.get("snaktype") != "value" or snak.get("property") != P1651
                    or data.get("type") != "string"
                    or not isinstance(identifier, str) or not VIDEO.fullmatch(identifier)):
                continue
            if identifier not in picked:
                if len(picked) >= cap:
                    continue
                picked[identifier] = []
            evidence = {"item": qid, "property": P1651, "statement": guid, "revision": revision,
                        "url": f"https://www.wikidata.org/w/index.php?title={qid}&oldid={revision}",
                        "license": LICENSE, "rank": claim["rank"]}
            qualifiers = statement_qualifiers(claim)
            if qualifiers:
                evidence["qualifiers"] = qualifiers
            if evidence not in picked[identifier]:
                picked[identifier].append(evidence)
    return [{"video_id": identifier, "source": "wikidata-structured-statement", "evidence": evidence}
            for identifier, evidence in picked.items()]


def available_in_de(item):
    details = item.get("contentDetails", {})
    if not isinstance(details, dict):
        return False
    if "regionRestriction" not in details:
        return True
    restrictions = details["regionRestriction"]
    if not isinstance(restrictions, dict):
        return False
    for kind in ("allowed", "blocked"):
        if kind in restrictions and (not isinstance(restrictions[kind], list)
                                     or any(not isinstance(code, str) or not re.fullmatch(r"[A-Z]{2}", code)
                                            for code in restrictions[kind])):
            return False
    return ("allowed" not in restrictions or "DE" in restrictions["allowed"]) and "DE" not in restrictions.get("blocked", [])


def hydrate(refs, api, cap, now, categories):
    """Metadata for a small approved pilot, separate from the CC0 references."""
    calls = (len(refs) + 49) // 50
    if calls > cap:
        raise ValueError("Hydration exceeds explicit API-call budget; reduce --max-videos.")
    expires = stamp(now + TTL)
    docs = []
    for offset in range(0, len(refs), 50):
        batch = {ref["video_id"]: ref for ref in refs[offset:offset + 50]}
        reply = api("videos", part="snippet,status,contentDetails", id=",".join(batch),
                    fields="items(id,snippet(title,channelId,channelTitle,categoryId,publishedAt),status(privacyStatus,embeddable),contentDetails(regionRestriction))")
        verified = {}
        for item in reply["items"]:
            ident, snippet, status = item.get("id"), item.get("snippet", {}), item.get("status", {})
            if (ident not in batch or ident in verified or status.get("privacyStatus") != "public"
                    or status.get("embeddable") is not True or not available_in_de(item)):
                continue
            if not all(isinstance(snippet.get(f), str) and snippet[f]
                       for f in ("title", "channelId", "publishedAt")):
                continue
            verified[ident] = {
                "video_id": ident, "source": "youtube-data-api", "region": "DE",
                "verified_at": stamp(now), "metadata_expires_at": expires,
                "row": {"$id": "v" + ident, "title": snippet["title"], "channelId": snippet["channelId"],
                        "category": categories.get(snippet.get("categoryId"), "Other"),
                        "publishedAt": snippet["publishedAt"]},
                "channel_title": snippet.get("channelTitle"),
            }
        docs.extend(verified[ident] for ident in batch if ident in verified)
    return docs


def write_exclusive(path, data):
    fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        json.dump(data, out, ensure_ascii=False, indent=2)
        out.write("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("qids", nargs="+", help="Reviewed, canonical Wikidata QIDs")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--snapshot", type=Path, help="Local wbgetentities JSON, no network")
    modes.add_argument("--fetch-wikidata", action="store_true", help="Fetch the supplied QIDs only")
    parser.add_argument("--max-videos", type=int, default=250)
    parser.add_argument("--references-out", type=Path)
    parser.add_argument("--metadata-out", type=Path, help="Explicit official YouTube lookup to a separate file")
    parser.add_argument("--youtube-calls", type=int, default=0, help="Per-invocation budget for metadata lookup")
    args = parser.parse_args()
    try:
        ids = item_ids(args.qids)
        if not 1 <= args.max_videos <= MAX_VIDEOS or not 0 <= args.youtube_calls <= 10:
            raise ValueError("Pilot bounds: 1–500 videos and 0–10 official metadata calls.")
        if args.metadata_out and (not args.youtube_calls or not args.references_out):
            raise ValueError("Metadata export requires a separate --references-out and positive --youtube-calls.")
        if args.metadata_out and args.metadata_out.resolve() == args.references_out.resolve():
            raise ValueError("Metadata and CC0 references require separate paths.")
        if any(p and p.exists() for p in (args.references_out, args.metadata_out)):
            raise ValueError("An output exists; no requests were made.")
        if not (args.snapshot or args.fetch_wikidata):
            if args.references_out or args.metadata_out:
                raise ValueError("Supply --snapshot or explicitly request --fetch-wikidata.")
            print(json.dumps({"qids": ids, "max_videos": args.max_videos, "network": False,
                              "writes_appwrite": False}))
            return
        if args.snapshot:
            if args.snapshot.stat().st_size > MAX_RESPONSE:
                raise ValueError("Local response exceeds the pilot bound.")
            payload = json.loads(args.snapshot.read_text())
        else:
            user_agent = os.environ.get("WIKIDATA_USER_AGENT", "").strip()
            if not user_agent:
                raise ValueError("Set WIKIDATA_USER_AGENT to a descriptive agent with operator contact.")
            payload = fetch_wikidata(ids, user_agent)
        refs = references(payload, ids, args.max_videos)
        docs = []
        if args.metadata_out:
            if not os.environ.get("YOUTUBE_API_KEY"):
                raise ValueError("Set YOUTUBE_API_KEY securely in the environment.")
            docs = hydrate(refs, OfficialAPI(os.environ["YOUTUBE_API_KEY"]), args.youtube_calls,
                           datetime.now(timezone.utc), json.loads(CATEGORIES.read_text()))
        if args.references_out:
            write_exclusive(args.references_out, refs)
        if args.metadata_out:
            write_exclusive(args.metadata_out, docs)
        print(json.dumps({"references": len(refs), "verified_metadata": len(docs),
                          "writes_appwrite": False}))
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RuntimeError) as err:
        parser.exit(1, f"Pilot stopped: {type(err).__name__}. Check QIDs, bounds, inputs, and access.\n")


if __name__ == "__main__":
    main()
