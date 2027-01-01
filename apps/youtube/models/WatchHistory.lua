local Model = require("data.model")
local History = Model:extend("youtubeWatchHistory")

local LIMIT = 150
local RETENTION = 30 * 24 * 60 * 60
local FIELDS = {"id", "title", "channel", "channelId", "thumbnail", "duration", "publishedAt", "views", "likes", "isShort", "playerRatio", "sequence", "openedAt"}

local function withinRetention(row)
	return row.openedAt and row.openedAt >= os.time() - RETENTION
end

function History:recent()
	return self:select(withinRetention, {order = "sequence desc", limit = LIMIT, fields = FIELDS})
end

function History:needsPruning()
	return self:count(function(row) return not withinRetention(row) end) > 0
end

function History:visited(video)
	local nextHistory = self:select(function(row) return row.id ~= video.id and withinRetention(row) end,
		{order = "sequence desc", limit = LIMIT - 1, fields = FIELDS})
	local last = self:select(nil, {order = "sequence desc", limit = 1})[1]
	local item = {}
	for _, field in ipairs(FIELDS) do item[field] = video[field] end
	item.sequence = (last and last.sequence or 0) + 1
	item.openedAt = os.time()
	table.insert(nextHistory, 1, item)
	return nextHistory
end

function History:replace(rows)
	for _, row in ipairs(self:select()) do row:delete() end
	for _, row in ipairs(rows) do self:create(row) end
end

return History
