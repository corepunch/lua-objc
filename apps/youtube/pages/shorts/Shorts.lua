local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Shelved = require("apps.youtube.pages.ShelfRoute")
local Shelves = require("apps.youtube.helpers.Shelves")

-- The Shorts shelves, and a shelf's own page.

local Shorts = Routes.extend(Shelved, {})
function Shorts:wanted() return "shorts" end
function Shorts:fetch(done, early) return self.app.shorts:load(done, early) end
function Shorts:data(state)
	local data = self:shelves(state, Shelves.shorts(self.rows), function(section)
		self.app.show("shortsShelf", {shelf = section.slug})
	end)
	data.portrait = true
	data.refreshing = self.pending ~= nil and data.state == "results"
	return data
end

-- One shelf of the Shorts feed, as a grid.
local ShortsShelf = Routes.extend(Videos, {view = "pages/shorts/ShortsGrid"})
function ShortsShelf:wanted() return self.args.shelf end
function ShortsShelf:fetch(done, early)
	local slug = self.args.shelf
	local function select(rows)
		if not rows then return end
		for _, section in ipairs(Shelves.shorts(rows)) do
			if section.slug == slug then
				self.shelf = section.title
				return section.videos
			end
		end
		return {}
	end
	return self.app.shorts:load(function(rows, message)
		if not rows then return done(nil, message) end
		done(select(rows))
	end, function(rows, notice)
		local selected = select(rows)
		if selected then early(selected, notice) end
	end)
end
function ShortsShelf:title() return self.shelf end

return {shorts = Shorts, shortsShelf = ShortsShelf}
