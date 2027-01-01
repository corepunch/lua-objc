local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local List = require("apps.youtube.pages.TopicRoute")
local Categories = require("apps.youtube.helpers.Categories")
local Shelves = require("apps.youtube.helpers.Shelves")
local Dismissals = require("apps.youtube.models.Dismissals")
local Preferences = require("apps.youtube.models.Preferences")

-- Start with broad interests, then mix entertainment, practical and specialist topics.
local topics = {}
for slug in string.gmatch([[
news music film comedy food gaming travel animals sports nature health science
technology space history education diy animation art business cars photography programming mathematics
]], "%S+") do
	table.insert(topics, assert(Categories.find(slug)))
end

local CHARTS = "charts"

local Home = Routes.extend(Videos, {view = "pages/home/Home", regular = true,
	queries = {submitSearch = true, openInterests = true}})

function Home:init()
	Videos.init(self)
	self.guest = Routes.extend(List, {app = self.app, topics = topics})
	self.guest:init()
end

function Home:focus(params, restoring)
	Videos.focus(self, params, restoring)
	if not restoring then self.guest.shown = 6 end
end

function Home:deactivate()
	Videos.deactivate(self)
	self.guest:deactivate()
end

function Home:before()
	Videos.before(self)
	local guest = self.guest
	if self.asked ~= CHARTS or (self.pending and #self.rows == 0) then
		guest:deactivate()
		return
	end
	-- Seed the list with popular videos. Missing charts use the channel feeds too.
	if guest.source ~= self.rows then
		guest:forget()
		guest.source = self.rows
		for _, section in ipairs(Shelves.charts(self.rows)) do
			guest.rows[section.slug] = section.videos
		end
	end
	if not self.pending then guest:before() end
end

function Home:more() self.guest:more() end

function Home:personal()
	local saved = Preferences:current()
	return self:signedIn() or #saved.interests > 0 or saved.historyEnabled
end

-- The charts need no account, so they are there when its server is not.
function Home:wanted()
	local generation, state, message = self:library(Preferences)
	if generation and not self:personal() then return CHARTS end
	if generation then generation, state, message = self:library(Dismissals) end
	if generation then
		return generation .. ":recommendations:" .. table.concat(Preferences:current().interests, ",")
	end
	if state == "error" and not self:signedIn() then return CHARTS end
	return nil, state, message
end

function Home:fetch(done, early)
	if self.asked == CHARTS then return self.app.api:popular(done, early) end
	return self.app.homeFeed(Preferences:followed(), done, early)
end

-- A dismissed video is hidden by its row, so one the server refuses to
-- dismiss is back when that row is.
function Home:list()
	local rows = {}
	for _, row in ipairs(self.rows) do
		if not Dismissals:find({videoId = row.id}) then table.insert(rows, row) end
	end
	return rows
end

function Home:data(state)
	local data
	if self.asked == CHARTS then
		data = self.pending and #self.rows == 0 and {state = "loading", sections = {}, handlers = {}} or self.guest:data(state, self.pending ~= nil)
		if data.state == "empty" and self.message then
			data.state, data.message = "error", self.message
		end
		data.rows, data.notice = self.rows, self.notice
	else
		data = Videos.data(self, state)
		data.videoAction, data.videoActionTitle = "dismiss", "Not interested"
		for _, row in ipairs(data.rows) do
			data.handlers["dismiss-" .. row.id] = function() Dismissals:dismiss(row.id) end
			data.handlers["context-" .. row.id] = self:menu(data.videoActionTitle, "dismiss-" .. row.id)
		end
	end
	data.toolbar = {view = "pages/shared/SearchToolbar", replaces = "search", preferences = true}
	data.fields = {query = ""}
	return data
end

function Home:submitSearch(command, field) return self:search(command, field) end
function Home:openInterests() self.app.show("interests") end

return {home = Home}
