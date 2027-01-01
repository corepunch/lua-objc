local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Shelved = require("apps.youtube.pages.ShelfRoute")
local Shelves = require("apps.youtube.helpers.Shelves")

-- The Shorts shelves, and a shelf's own page.

local Shorts = Routes.extend(Shelved, {})
function Shorts:wanted() return "shorts" end
function Shorts:fetch(done) return self.app.shorts:load(done) end
function Shorts:data(state)
	local data = self:shelves(state, Shelves.shorts(self.rows), function(section)
		self.app.show("shortsShelf", {shelf = section.slug})
	end)
	data.portrait = true
	return data
end

-- One shelf of the Shorts feed, as a grid.
local ShortsShelf = Routes.extend(Videos, {view = "pages/shorts/ShortsGrid"})
function ShortsShelf:wanted() return self.args.shelf end
function ShortsShelf:fetch(done)
	local slug = self.args.shelf
	return self.app.shorts:load(function(rows, message)
		if not rows then return done(nil, message) end
		for _, section in ipairs(Shelves.shorts(rows)) do
			if section.slug == slug then
				self.shelf = section.title
				return done(section.videos)
			end
		end
		done({})
	end)
end
function ShortsShelf:title() return self.shelf end

return {shorts = Shorts, shortsShelf = ShortsShelf}
