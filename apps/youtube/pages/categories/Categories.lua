local Routes = require("data.routes")
local List = require("apps.youtube.pages.TopicRoute")
local Videos = require("apps.youtube.pages.VideoRoute")
local Categories = require("apps.youtube.helpers.Categories")
local Preferences = require("apps.youtube.models.Preferences")

local Category = Routes.extend(Videos, {})
function Category:wanted()
	local category = Categories.find(self.args.slug)
	if not category then return nil, "error", "There is no such category." end
	return category.slug
end
function Category:fetch(done, early) return List.loadVideos(self.app, Categories.find(self.args.slug), false, done, early) end
function Category:title()
	local category = Categories.find(self.args.slug)
	return category and category.title
end
-- The window shows no title: the page names its topic.
function Category:data(state)
	local data = Videos.data(self, state)
	data.heading = data.title
	if data.title then
		data.toolbar = {view = "pages/categories/CategoryToolbar", followed = Preferences:follows(data.title)}
	end
	return data
end
function Category:toggleTopic() self:followTopic(self.args.slug) end

return {categories = List, category = Category}
