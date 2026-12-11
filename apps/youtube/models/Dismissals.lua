local Model = require("data.model")

local Dismissals = Model:extend("video-dismissals", {
	remote = "private",
	fields = {videoId = "string(11)"},
})

function Dismissals:dismiss(videoId)
	return self:find({videoId = videoId}) or self:create({videoId = videoId})
end

function Dismissals:clear()
	for _, row in ipairs(self:all()) do row:delete() end
end

return Dismissals
