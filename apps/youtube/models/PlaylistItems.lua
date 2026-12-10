local Model = require("data.model")
return Model:extend("playlist-items", {
	remote = "private", tablePermissions = {},
	fields = {userId = "string(36)", playlistId = "string(36)", videoId = "string(11)"},
	indexes = {{"userId", "playlistId", "createdAt", key = "byPlaylist"},
		{"userId", "playlistId", "videoId", key = "uniqueItem", unique = true}},
})
