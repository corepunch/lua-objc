-- The Shorts feed, kept for ten minutes: the shelves, a shelf's own page and
-- every window read one answer.
local Shorts = {}
Shorts.__index = Shorts

local CACHE_SECONDS = 600

function Shorts.new(api)
	return setmetatable({api = api}, Shorts)
end

function Shorts:load(done)
	local feed = self.feed
	if feed and os.time() < feed.expires then return done(feed.rows) end
	return self.api:shorts(function(rows, message)
		if rows then self.feed = {rows = rows, expires = os.time() + CACHE_SECONDS} end
		done(rows, message)
	end)
end

return Shorts
