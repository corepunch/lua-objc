local Model = require("data.model")
return Model:extend("catalog-videos", {
	remote = "public", tablePermissions = {'read("any")'},
	fields = {videoId = "string(11)", title = "string(255)", channelId = "string(128)", channel = "string(255)", thumbnail = "url?",
		duration = "string(32)?", category = "string(80)", publishedAt = "datetime", refreshedAt = "datetime"},
	indexes = {{"channelId", "publishedAt desc", key = "byChannel"},
		{"refreshedAt", key = "byRefresh"}},
})
