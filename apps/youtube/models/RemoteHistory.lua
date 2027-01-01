local Model = require("data.model")

-- The watched videos an account syncs for its recommendations, only while its
-- preferences say so. History on this Mac is models/WatchHistory.lua.
local History = Model:extend("watch-events", {
	remote = "private",
	fields = {videoId = "string(11)", channelId = "string(128)", visitedAt = "datetime"},
})

local RETENTION = 30 * 24 * 60 * 60

local function stamp(time)
	return os.date("!%Y-%m-%dT%H:%M:%SZ", time)
end

-- One event per video; events older than 30 days leave with each new one.
function History:remember(video, now)
	local cutoff = stamp(now - RETENTION)
	for _, row in ipairs(self:all()) do
		if row.visitedAt < cutoff then row:delete() end
	end
	local row, visitedAt = self:find({videoId = video.id}), stamp(now)
	if row then return row:update({channelId = video.channelId, visitedAt = visitedAt}) end
	return self:create({videoId = video.id, channelId = video.channelId, visitedAt = visitedAt})
end

function History:clear()
	for _, row in ipairs(self:all()) do row:delete() end
end

return History
