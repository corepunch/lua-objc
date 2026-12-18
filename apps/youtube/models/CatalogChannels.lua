local Model = require("data.model")
-- The uploads playlist is "UU" + the channel ID after "UC"; it is not stored.
return Model:extend("catalog-channels", {
	remote = "public", tablePermissions = {'read("any")'},
	fields = {title = "string(255)", thumbnail = "url?", refreshedAt = "datetime",
		verifiedAt = "datetime?", expiresAt = "datetime?"},
	indexes = {{"refreshedAt", key = "byRefresh"}, {"expiresAt", key = "byExpiry"}},
})
