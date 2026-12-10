local Model = require("data.model")
return Model:extend("catalog-channels", {
	remote = "public", tablePermissions = {'read("any")'},
	fields = {title = "string(255)", thumbnail = "url?", uploads = "string(128)", refreshedAt = "datetime"},
	indexes = {{"refreshedAt", key = "byRefresh"}},
})
