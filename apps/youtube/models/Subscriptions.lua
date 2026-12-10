local Model = require("data.model")

local Subscriptions = Model:extend("subscriptions", {
	remote = "private",
	tablePermissions = {},
	fields = {userId = "string(36)", channelId = "string(128)"},
	indexes = {{"channelId", key = "byChannel"}, {"userId", "channelId", key = "uniqueUserItem", unique = true}},
	constraints = {
		channelId = function(_, id)
			if type(id) ~= "string" or #id == 0 or #id > 128 or not id:match("^[%w_%-]+$") then
				return "A valid channel ID is required."
			end
		end,
	},
})

return Subscriptions
