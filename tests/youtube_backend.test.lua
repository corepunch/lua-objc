for _, test in ipairs({"test.mjs", "catalog.test.mjs", "apple-sign-in.test.mjs"}) do
	local ok = os.execute("node apps/youtube/backend/" .. test)
	assert(ok, "Video Browser backend tests failed: " .. test)
end
