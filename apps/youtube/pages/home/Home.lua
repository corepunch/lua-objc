local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Shelved = require("apps.youtube.pages.ShelfRoute")
local Categories = require("apps.youtube.helpers.Categories")
local Shelves = require("apps.youtube.helpers.Shelves")

-- The Home charts, and a chart's own page.

local Home = Routes.extend(Shelved, {regular = true})
function Home:wanted() return "charts" end
function Home:fetch(done) return self.app.api:popular(done) end
function Home:data(state)
	return self:shelves(state, Shelves.charts(self.rows), function(section)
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

return {home = Home, category = Category}
