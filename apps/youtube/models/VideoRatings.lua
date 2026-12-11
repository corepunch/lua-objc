local Model = require("data.model")

local Ratings = Model:extend("video-ratings", {
	remote = "private",
	fields = {videoId = "string(11)", rating = "enum(like|dislike)"},
	constraints = {
		videoId = function(_, id)
			if type(id) ~= "string" or #id ~= 11 or not id:match("^[%w_%-]+$") then
				return "A valid video ID is required."
			end
		end,
		rating = function(_, value)
			if value ~= "like" and value ~= "dislike" then return "Choose like or dislike." end
		end,
	},
})

function Ratings:of(videoId)
	local row = self:find({videoId = videoId})
	return row and row.rating
end

-- `rating` nil clears the video's rating.
function Ratings:rate(videoId, rating)
	local row = self:find({videoId = videoId})
	if not rating then return not row or row:delete() end
	if row then return row:update({rating = rating}) end
	return self:create({videoId = videoId, rating = rating})
end

return Ratings
