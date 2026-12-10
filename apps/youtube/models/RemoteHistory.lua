local Model = require("data.model")
local History = Model:extend("watch-events", {
	remote = "private", tablePermissions = {},
	fields = {userId = "string(36)", videoId = "string(11)", channelId = "string(128)", visitedAt = "datetime"},
	indexes = {{"userId", "videoId", key = "uniqueItem", unique = true},
		{"userId", "visitedAt desc", key = "recent"}},
})

function History:remember(video, visitedAt)
	local row = self:find({videoId = video.id})
	if row then row.channelId, row.visitedAt = video.channelId, visitedAt
	else table.insert(Model.db[self.tableName], {id = video.id, videoId = video.id,
		channelId = video.channelId, visitedAt = visitedAt}) end
end

return History
