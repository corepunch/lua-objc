local Model = require("data.model")
return Model:extend("subscription-groups", {
	remote = "private", tablePermissions = {},
	fields = {userId = "string(36)", name = "string(100)", channelIds = "string(128)[]"},
	indexes = {{"userId", "createdAt", key = "byUser"}},
})
