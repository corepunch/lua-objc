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
local function shelf(rows, single)
	if single then return table.move(rows, 1, math.min(6, #rows), 1, {}) end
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
local function loadVideos(app, category, onShelf, done, early)
	local stopped
	local verified = app.verifyVideos(function(videos, message)
		if stopped then return end
		videos = videos and VideoFormat.regular(videos)
		done(videos and (onShelf and shelf(videos, #category.channels == 1) or videos), message)
	end, early and function(videos)
		if stopped then return end
		videos = VideoFormat.regular(videos)
		if #videos > 0 then early(onShelf and shelf(videos, #category.channels == 1) or videos) end
	end, onShelf and #category.channels == 1 and 6 or nil)
	local cancelFeed = app.feeds:load(category.channels, function(rows, message)
		if stopped then return end
		verified:offer(rows, true, message)
	end, early and function(rows)
		if not stopped then verified:offer(rows, false) end
	end)
	return function()
		stopped = true
		verified:cancel()
		if cancelFeed then cancelFeed() end
	end
end

function List:init()
	self.topics = self.topics or Categories
	self.reserved = {}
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
	self.reserved = {}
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
	for slug, request in pairs(pending) do
		self.rows[slug] = nil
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
			end, function(rows)
				if self.pending[slug] ~= request then return end
				self.rows[slug] = rows
				if not asking then self.app.refresh() end
			end)
			asking = false
		end
	end
end

function List:data(_, waitingForCharts)
	local sections, handlers, failure = {}, {}, nil
	-- Preserve space above a shelf that is already on screen, even if an
	-- earlier topic turns out to have no playable uploads.
	local last = 0
	for i = self.shown, 1, -1 do
		local rows = self.rows[self.topics[i].slug]
		if rows and #rows > 0 then last = i; break end
	end
	for index = 1, self.shown do
		local category = self.topics[index]
		local slug = category.slug
		local rows = self.rows[slug]
		failure = failure or self.failures[slug]
		local loading = self.pending[slug] or waitingForCharts
		if loading or (rows and #rows > 0) or (index < last and self.reserved[slug]) then
			if loading then self.reserved[slug] = true end
			table.insert(sections, {slug = slug, title = category.title, videos = rows,
				empty = not loading and (not rows or #rows == 0)})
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
