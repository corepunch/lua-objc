local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Categories = require("apps.youtube.helpers.Categories")
local Shelves = require("apps.youtube.helpers.Shelves")

-- What YouTube shows everyone: the Home charts and a chart's own page, the
-- Shorts shelves and a shelf's own page, and Search.

-- A page of shelves: each heading opens the shelf's own page.
local function shelved(page, state, sections, open)
	local data = Videos.data(page, state)
	data.sections = data.state == "results" and sections or {}
	if data.state == "results" and #data.sections == 0 then data.state = "empty" end
	for _, section in ipairs(data.sections) do
		data.handlers["category-" .. section.slug] = function() open(section) end
	end
	return data
end

local Home = Routes.extend(Videos, {view = "pages/Shelves", regular = true})
function Home:wanted() return "charts" end
function Home:fetch(done) return self.app.api:popular(done) end
function Home:data(state)
	return shelved(self, state, Shelves.charts(self.rows), function(section)
		self.app.show("category", {slug = section.slug})
	end)
end

local Category = Routes.extend(Videos, {regular = true})
function Category:wanted()
	local category = Categories.find(self.args.slug)
	if not category then return nil, "error", "YouTube has no such chart." end
	return category.slug
end
function Category:fetch(done) return self.app.api:popularCategory(Categories.find(self.args.slug), done) end
function Category:title()
	local category = Categories.find(self.args.slug)
	return category and category.title
end

local Shorts = Routes.extend(Videos, {view = "pages/Shelves"})
function Shorts:wanted() return "shorts" end
function Shorts:fetch(done) return self.app.shorts:load(done) end
function Shorts:data(state)
	local data = shelved(self, state, Shelves.shorts(self.rows), function(section)
		self.app.show("shortsShelf", {shelf = section.slug})
	end)
	data.portrait = true
	return data
end

-- One shelf of the Shorts feed, as a grid.
local ShortsShelf = Routes.extend(Videos, {view = "pages/ShortsGrid"})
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

local Search = Routes.extend(Videos, {view = "pages/Search"})
function Search:wanted()
	local query = self.args.query or ""
	return query == "" and "discovery" or "search:" .. query
end
function Search:fetch(done, early)
	if not self.args.query or self.args.query == "" then return self.app.discovery:load(done, early) end
	return self.app.api:search(self.args.query, done)
end
function Search:title()
	local query = self.args.query or ""
	return query ~= "" and query or nil
end
function Search:data(state)
	local data = Videos.data(self, state)
	data.query, data.toolbar = self.args.query or "", {search = true}
	data.discovering = data.query == ""
	if data.discovering then
		data.sections = {}
		local current
		for _, row in ipairs(data.rows) do
			if not current or current.title ~= row.topic then
				current = {title = row.topic, videos = {}}
				table.insert(data.sections, current)
			end
			table.insert(current.videos, row)
		end
	end
	return data
end

return {home = Home, category = Category, shorts = Shorts, shortsShelf = ShortsShelf, search = Search}
