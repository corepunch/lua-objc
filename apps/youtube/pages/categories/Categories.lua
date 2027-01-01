local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local Videos = require("apps.youtube.pages.VideoRoute")
local Categories = require("apps.youtube.helpers.Categories")
local Preferences = require("apps.youtube.models.Preferences")

-- A shelf per topic, and a topic's own page. Shelves are added as the
-- person scrolls down to them (`more`), so the page asks for the topics
-- someone looks at and not for all of them.
local STEP, SHELF_LIMIT, CHANNEL_LIMIT = 4, 10, 3
-- How long the page shows the same videos before it asks again, in seconds.
local FRESH = 1800

local List = Routes.extend(Route, {view = "pages/categories/Categories"})

-- The newest videos, without letting one busy channel fill the shelf.
local function shelf(rows)
	local videos, counts = {}, {}
	for _, row in ipairs(rows) do
		local count = (counts[row.channel] or 0) + 1
		counts[row.channel] = count
		if count <= CHANNEL_LIMIT then table.insert(videos, row) end
		if #videos == SHELF_LIMIT then break end
	end
	return videos
end

function List:init()
	-- By slug: a shelf's rows, or the message of its failure.
	self.rows, self.failures, self.pending, self.shown, self.since = {}, {}, {}, STEP, os.time()
end

function List:focus(_, restoring)
	self.shown = STEP
	if not restoring and os.time() - self.since > FRESH then self:forget() end
end

function List:forget()
	self:deactivate()
	self.rows, self.failures, self.since = {}, {}, os.time()
end

function List:retry()
	self:forget()
end

function List:more()
	self.shown = math.min(self.shown + STEP, #Categories)
end

function List:deactivate()
	local pending = self.pending
	self.pending = {}
	for _, request in pairs(pending) do
		if request.cancel then request.cancel() end
	end
end

function List:before()
	for index = 1, self.shown do
		local category = Categories[index]
		local slug = category.slug
		if not self.rows[slug] and not self.failures[slug] and not self.pending[slug] then
			local request, asking = {}, true
			self.pending[slug] = request
			request.cancel = self.app.feeds:load(category.channels, function(rows, message)
				if self.pending[slug] ~= request then return end
				self.pending[slug] = nil
				self.rows[slug] = rows and shelf(rows)
				self.failures[slug] = message
				-- An answer given at once is drawn by the request being made now.
				if not asking then self.app.refresh() end
			end)
			asking = false
		end
	end
end

function List:data()
	local sections, handlers, failure = {}, {}, nil
	for index = 1, self.shown do
		local category = Categories[index]
		local slug = category.slug
		local rows = self.rows[slug]
		failure = failure or self.failures[slug]
		-- A shelf on its way holds its place; one that failed or is empty goes.
		if self.pending[slug] or rows and #rows > 0 then
			table.insert(sections, {slug = slug, title = category.title, videos = rows})
			handlers["category-" .. slug] = function() self.app.show("category", {slug = slug}) end
			for _, row in ipairs(rows or {}) do
				handlers["play-" .. row.id] = function(_, _, commandClick) self.app.play(row, rows, commandClick) end
			end
		end
	end
	return {state = #sections > 0 and "results" or "error", message = failure or "There are no recent videos.",
		sections = sections, handlers = handlers}
end

local Category = Routes.extend(Videos, {})
function Category:wanted()
	local category = Categories.find(self.args.slug)
	if not category then return nil, "error", "There is no such category." end
	return category.slug
end
function Category:fetch(done) return self.app.feeds:load(Categories.find(self.args.slug).channels, done) end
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
