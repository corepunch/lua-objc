local Model = require("data.model")
return Model:extend("video-dismissals", {
	remote = "private", tablePermissions = {},
	fields = {userId = "string(36)", videoId = "string(11)"},
	indexes = {{"userId", "videoId", key = "uniqueItem", unique = true}},
})
