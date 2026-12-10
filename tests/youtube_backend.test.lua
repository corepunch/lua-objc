local ok = os.execute("node apps/youtube/backend/test.mjs")
assert(ok, "Video Browser backend tests failed")
