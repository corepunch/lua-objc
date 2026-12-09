local Model = require("data.model")
local Marks = Model:extend("youtubeVideoMarks")

local fields = {"id", "title", "channel", "thumbnail", "duration", "liked", "bookmarked"}

function Marks:nextMark(video, flag)
	local previous = self:find(video.id)
	local nextMark = {
		id = video.id, title = video.title, channel = video.channel,
		thumbnail = video.thumbnail, duration = video.duration,
		liked = previous and previous.liked or false,
		bookmarked = previous and previous.bookmarked or false,
	}
	nextMark[flag] = not nextMark[flag]
	return nextMark
end

function Marks:snapshot(mark)
	local rows = self:select(function(row) return row.id ~= mark.id end, {fields = fields})
	if mark.liked or mark.bookmarked then table.insert(rows, mark) end
	return rows
end

function Marks:apply(mark)
	local previous = self:find(mark.id)
	if previous then previous:delete() end
	if mark.liked or mark.bookmarked then self:create(mark) end
end

function Marks:bookmarks()
	return self:select({bookmarked = true}, {order = "title"})
end

return Marks
