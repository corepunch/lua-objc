local ok = os.execute([[python3 - <<'PY'
import importlib.util
spec = importlib.util.spec_from_file_location("catalog_import", "scripts/youtube/import_catalog.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
def item(identifier):
	return {"id": identifier, "snippet": {"channelId": "UC" + str(int(identifier) // 10).zfill(22),
		"title": "Video", "channelTitle": "Channel", "publishedAt": "2026-12-01T00:00:00Z", "categoryId": "27"}}
rows = [{"video_id": str(index).zfill(11)} for index in range(1100)]
rows.insert(1, {"video_id": rows[0]["video_id"]})
rows.insert(2, {"video_id": "invalid"})
selected, unavailable = module.select_videos(rows, lambda ids: [item(identifier) for identifier in ids if identifier != "00000000001"])
assert len(selected) == len({video["id"] for video in selected}) == 1000
assert unavailable == 1
assert all(sum(video["snippet"]["channelId"] == row["snippet"]["channelId"] for video in selected) <= 10 for row in selected)
record = module.video_record(selected[0])
assert record == {"$id": "v" + selected[0]["id"], "title": "Video", "channelId": selected[0]["snippet"]["channelId"],
	"category": "Education", "publishedAt": "2026-12-01T00:00:00Z"}, "a video row stores only underivable fields"
try:
	module.select_videos(rows[:2], lambda ids: [item(identifier) for identifier in ids])
	raise AssertionError("an incomplete seed must not be reported as a successful import")
except ValueError as error:
	assert "expected 1000" in str(error)
import os, pathlib, tempfile
with tempfile.TemporaryDirectory() as root:
	module.ROOT = pathlib.Path(root)
	(module.ROOT / ".env").write_text("APPWRITE_API_KEY=project\nYOUTUBE_API_KEY=file\n")
	os.environ.update(APPWRITE_API_KEY="another", YOUTUBE_API_KEY="shell")
	values = module.credentials()
	assert values["APPWRITE_API_KEY"] == "project", "the project's own key wins over the shell's"
	assert values["YOUTUBE_API_KEY"] == "shell"
print("Dataset uniqueness, exact size, availability, diversity and normalization regressions passed.")
PY
]])
assert(ok, "YouTube catalog import regressions failed")
