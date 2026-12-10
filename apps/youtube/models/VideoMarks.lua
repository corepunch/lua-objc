local Model = require("data.model")
local Marks = Model:extend("youtubeVideoMarks")

local fields = {"id", "title", "channel", "thumbnail", "duration", "liked", "disliked", "bookmarked"}
local oppositeRating = {liked = "disliked", disliked = "liked"}

function Marks:nextMark(video, flag)
	local previous = self:find(video.id)
	local nextMark = {
		id = video.id, title = video.title, channel = video.channel,
		thumbnail = video.thumbnail, duration = video.duration,
		liked = previous and previous.liked or false,
		disliked = previous and previous.disliked or false,
		bookmarked = previous and previous.bookmarked or false,
	}
	nextMark[flag] = not nextMark[flag]
	if nextMark[flag] and oppositeRating[flag] then nextMark[oppositeRating[flag]] = false end
	return nextMark
end

function Marks:snapshot(mark)
	local rows = self:select(function(row) return row.id ~= mark.id end, {fields = fields})
	if mark.liked or mark.disliked or mark.bookmarked then table.insert(rows, mark) end
	return rows
end

function Marks:apply(mark)
	local previous = self:find(mark.id)
	if previous then previous:delete() end
	if mark.liked or mark.disliked or mark.bookmarked then self:create(mark) end
end

function Marks:bookmarks()
	return self:select({bookmarked = true}, {order = "title"})
end

return Marks
