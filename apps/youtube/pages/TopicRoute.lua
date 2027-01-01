local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local Categories = require("apps.youtube.helpers.Categories")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")

-- A shelf per topic, and a topic's own page. Shelves are added as the
-- person scrolls down to them (`more`), so the page asks for the topics
-- someone looks at and not for all of them.
local STEP, SHELF_LIMIT, CHANNEL_LIMIT = 4, 10, 3
-- How long the page shows the same videos before it asks again, in seconds.
local FRESH = 1800

local List = Routes.extend(Route, {view = "pages/shared/Topics"})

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

-- Feeds supply the order and publication dates. Ask for statistics and
-- duration only for the videos that will actually appear on this page.
local function loadVideos(app, category, onShelf, done)
	local stopped, cancelDetails
	local cancelFeed = app.feeds:load(category.channels, function(rows, message)
		if stopped then return end
		if not rows or #rows == 0 then return done(rows, message) end
		local selected = onShelf and shelf(rows) or rows
		cancelDetails = app.api:withPlaybackDetails(selected, function(videos)
			if stopped then return end
			if videos then return done(videos) end
			-- Keep the public feed usable during quota or network failures.
			local fallback, today = {}, os.date("!*t")
			for i, row in ipairs(selected) do
				local copy = {}
				for key, value in pairs(row) do copy[key] = value end
				VideoFormat.cardMetadata(copy, today)
				fallback[i] = copy
			end
			done(fallback)
		end)
	end)
	return function()
		stopped = true
		if cancelDetails then cancelDetails() elseif cancelFeed then cancelFeed() end
	end
end

function List:init()
	self.topics = self.topics or Categories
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
	self.shown = math.min(self.shown + STEP, #self.topics)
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
		local category = self.topics[index]
		local slug = category.slug
		if not self.rows[slug] and not self.failures[slug] and not self.pending[slug] then
			local request, asking = {}, true
			self.pending[slug] = request
			request.cancel = loadVideos(self.app, category, true, function(rows, message)
				if self.pending[slug] ~= request then return end
				self.pending[slug] = nil
				self.rows[slug] = rows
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
		local category = self.topics[index]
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
	return {state = #sections > 0 and "results" or (failure and "error" or "empty"), message = failure,
		sections = sections, handlers = handlers}
end

List.loadVideos = loadVideos
return List
