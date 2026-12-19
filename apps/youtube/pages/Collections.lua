local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local History = require("apps.youtube.models.WatchHistory")
local Marks = require("apps.youtube.models.VideoMarks")

-- Lists the app already holds: what was watched and what was bookmarked on
-- this Mac, and what to watch after a video. Each is asked from its model
-- or the window on every request; nothing is fetched.

local function listed(rows, state, app)
	local handlers = {}
	for _, row in ipairs(rows) do
		handlers["play-" .. row.id] = function(_, _, commandClick) app.play(row, rows, commandClick) end
	end
	return {state = #rows > 0 and "results" or "empty", rows = rows, failure = state.error, handlers = handlers}
end

-- <Page collection="history"> and <Page collection="bookmarks">.
local Collection = Routes.extend(Route, {view = "pages/Videos"})

function Collection:data(state)
	local history = self.params.collection == "history"
	local data = listed(history and History:recent() or Marks:bookmarks(), state, self.app)
	if history then data.toolbar = {clearHistory = true} end
	return data
end

function Collection:clearHistory()
	local confirmed = self.app.confirm({title = "Clear Watch History?", confirm = "Clear History",
		message = "This clears Video Browser’s local history on this Mac. Your YouTube history is managed in YouTube."})
	if confirmed then Routes.assert(self:flow("LocalLibrary"):clearHistory()) end
end

-- /suggested/<video>: the videos suggested beside one this window played.
local Suggested = Routes.extend(Route, {view = "pages/Videos"})

function Suggested:focus(params) self.args = params end
function Suggested:location() return self.args end
function Suggested:data(state)
	return listed(self.app.suggestions(self.args.video), state, self.app)
end

return {collection = Collection, suggested = Suggested}
