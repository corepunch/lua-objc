-- Two pages: a list and an album, which can open another album over itself.
local Albums = require("demo.page-stack.models.Albums")

return {
	albums = {
		view = "pages/Albums",
		data = function(self)
			local handlers, rows = {}, {}
			for index, album in ipairs(Albums:all()) do
				rows[index] = {action = "open_" .. index, title = album.name .. " · " .. album.plays .. " plays"}
				handlers["open_" .. index] = function() self.app.push("album", {album = album.id}) end
			end
			return {rows = rows, handlers = handlers}
		end,
	},
	album = {
		view = "pages/Album",
		toolbar = "layouts/AlbumToolbar",
		before = function(self) self.album = Albums:find(self.params.album) end,
		data = function(self)
			return {navigationTitle = self.album.name, plays = self.album.plays, busy = self.locked == true}
		end,
		play = function(self) self.album:play() end,
		lock = function(self) self.locked = not self.locked end,
		related = function(self) self.app.push("album", {album = self.album.related}) end,
		home = function(self) self.app.popToRoot() end,
	},
}
