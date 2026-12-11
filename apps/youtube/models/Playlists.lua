local Model = require("data.model")
local Items = require("apps.youtube.models.PlaylistItems")

local Playlists, Playlist = Model:extend("playlists", {
	remote = "private",
	fields = {name = "string(100)"},
	constraints = {
		name = function(_, name)
			local length = type(name) == "string" and utf8.len(name)
			if not length or length < 1 or length > 100 then return "Enter a name of up to 100 characters." end
		end,
	},
})

function Playlists:named()
	return self:select(nil, {order = "name"})
end

-- The playlist goes with its saved items; the videos and the other
-- playlists stay.
function Playlist:remove()
	for _, item in ipairs(Items:select({playlistId = self.id})) do item:delete() end
	return self:delete()
end

return Playlists
