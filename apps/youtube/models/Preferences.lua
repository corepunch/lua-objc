local Model = require("data.model")
return Model:extend("preferences", {
	remote = "private", tablePermissions = {},
	fields = {userId = "string(36)", historyEnabled = "boolean", interests = "string(80)[]"},
	indexes = {{"userId", key = "uniqueUser", unique = true}},
})
