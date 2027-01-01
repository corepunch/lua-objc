local Routes = require("data.routes")
local Listed = require("apps.youtube.pages.ListRoute")
local History = require("apps.youtube.models.WatchHistory")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")
local Marks = require("apps.youtube.models.VideoMarks")

-- What was watched and what was bookmarked on this Mac.

-- <Page collection="history"> and <Page collection="bookmarks">.
local Collection = Routes.extend(Listed, {})

function Collection:data(state)
	local history = self.params.collection == "history"
	local data = self:listed(VideoFormat.localCards(history and History:recent() or Marks:bookmarks()), state)
	if history then data.toolbar = {view = "pages/history/Toolbar"} end
	return data
end

function Collection:clearHistory()
	local confirmed = self.app.confirm({title = "Clear Watch History?", confirm = "Clear History",
		message = "This clears Video Browser’s local history on this Mac. Your YouTube history is managed in YouTube."})
	if confirmed then Routes.assert(self:flow("LocalLibrary"):clearHistory()) end
end

return {collection = Collection}
