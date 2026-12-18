local Model = require("data.model")
-- Row $id is "v" + the YouTube video ID: Appwrite IDs cannot start with the
-- "-" or "_" a video ID may, and one prefixed key spares a videoId column.
-- Channel titles live in catalog-channels; freshness is the channel's.
return Model:extend("catalog-videos", {
	remote = "public", tablePermissions = {'read("any")'},
	fields = {title = "string(255)", channelId = "string(24)", category = "string(32)", publishedAt = "datetime",
		verifiedAt = "datetime?", expiresAt = "datetime?"},
	indexes = {
		{"channelId", "publishedAt desc", key = "byChannel"},
		{"category", "publishedAt desc", key = "byCategory"},
		{"publishedAt desc", key = "byPublishedAt"},
		{"expiresAt", key = "byExpiry"},
	},
})
