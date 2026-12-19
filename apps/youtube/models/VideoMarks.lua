local Model = require("data.model")
local Marks = Model:extend("youtubeVideoMarks")

local fields = {"id", "title", "channel", "channelId", "thumbnail", "duration", "isShort", "playerRatio", "bookmarked"}

function Marks:nextMark(video)
	local previous = self:find(video.id)
	local nextMark = {
		id = video.id, title = video.title, channel = video.channel, channelId = video.channelId,
		thumbnail = video.thumbnail, duration = video.duration, isShort = video.isShort, playerRatio = video.playerRatio,
		bookmarked = not (previous and previous.bookmarked),
	}
	return nextMark
end

function Marks:snapshot(mark)
	local rows = self:select(function(row) return row.id ~= mark.id end, {fields = fields})
	if mark.bookmarked then table.insert(rows, mark) end
	return rows
end

function Marks:apply(mark)
	local previous = self:find(mark.id)
	if previous then previous:delete() end
	if mark.bookmarked then self:create(mark) end
end

function Marks:bookmarks()
	return self:select({bookmarked = true}, {order = "title"})
end

return Marks
