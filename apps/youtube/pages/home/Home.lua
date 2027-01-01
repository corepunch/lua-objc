local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Shelved = require("apps.youtube.pages.ShelfRoute")
local Shelves = require("apps.youtube.helpers.Shelves")
local Dismissals = require("apps.youtube.models.Dismissals")
local Preferences = require("apps.youtube.models.Preferences")

-- Home: the search field, over the videos recommended to the account. A
-- guest who has not said what they like has nothing to be recommended from
-- and sees YouTube's popular videos, a shelf per chart.
local CHARTS = "charts"

local Home = Routes.extend(Shelved, {view = "pages/home/Home", regular = true,
	queries = {submitSearch = true, openPreferences = true}})

function Home:personal()
	local saved = Preferences:current()
	return self:signedIn() or #saved.interests > 0 or saved.historyEnabled
end

-- The charts need no account, so they are there when its server is not.
function Home:wanted()
	local generation, state, message = self:library()
	if generation then return self:personal() and generation .. ":recommendations" or CHARTS end
	if state == "error" and not self:signedIn() then return CHARTS end
	return nil, state, message
end

function Home:fetch(done)
	if self.asked == CHARTS then return self.app.api:popular(done) end
	local cancelDetails
	local cancel = self.app.recommendations:load(function(rows, message)
		if not rows then return done(nil, message) end
		cancelDetails = self.app.api:withPlaybackDetails(rows, done)
	end)
	return function()
		if cancelDetails then cancelDetails() elseif cancel then cancel() end
	end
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
		data = self:shelves(state, Shelves.charts(self.rows), function(section)
			self.app.show("category", {slug = section.slug})
		end)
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
function Home:openPreferences() self.app.openSettings() end

return {home = Home}
