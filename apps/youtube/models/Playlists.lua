local Model = require("data.model")
return Model:extend("playlists", {
	remote = "private", tablePermissions = {},
	fields = {userId = "string(36)", name = "string(100)", kind = "enum(playlist|watchLater)"},
	indexes = {{"userId", "createdAt", key = "byUser"}},
})
