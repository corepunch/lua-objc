local Model = require("data.model")

local Items = Model:extend("playlist-items", {
	remote = "private",
	fields = {playlistId = "string(36)", videoId = "string(11)"},
	-- Watch Later is the one list every account has: its items carry this
	-- ID and no playlists row stands for it, so it cannot be renamed or
	-- deleted and two devices cannot create it twice.
	watchLater = "watch-later",
})

function Items:has(playlistId, videoId)
	return self:find({playlistId = playlistId, videoId = videoId}) ~= nil
end

function Items:set(playlistId, videoId, saved)
	local rows = self:select({playlistId = playlistId, videoId = videoId})
	if saved then
		if rows[1] then return rows[1] end
		return self:create({playlistId = playlistId, videoId = videoId})
	end
	for _, row in ipairs(rows) do row:delete() end
	return true
end

-- The saved videos of a list, oldest first; one saved a moment ago has no
-- server time yet and is last.
function Items:videoIds(playlistId)
	local ids = {}
	for _, item in ipairs(self:select({playlistId = playlistId}, {order = "createdAt"})) do
		table.insert(ids, item.videoId)
	end
	return ids
end

return Items
