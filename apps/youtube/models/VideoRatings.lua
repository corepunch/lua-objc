local Model = require("data.model")

local Ratings = Model:extend("video-ratings", {
	remote = "private",
	tablePermissions = {},
	fields = {userId = "string(36)", videoId = "string(11)", rating = "enum(like|dislike)"},
	indexes = {{"videoId", key = "byVideo"}, {"userId", "videoId", key = "uniqueUserItem", unique = true}},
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

return Ratings
