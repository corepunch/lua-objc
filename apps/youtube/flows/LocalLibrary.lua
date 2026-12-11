local Flow = require("data.flow")
local History = require("apps.youtube.models.WatchHistory")
local Marks = require("apps.youtube.models.VideoMarks")
local Preferences = require("apps.youtube.models.Preferences")
local Synced = require("apps.youtube.models.RemoteHistory")

-- What is kept on this Mac: the watch history and the bookmarks. Each is a
-- document the `documents` service writes; the models change only once the
-- document is saved, so a list never shows what the disk does not hold.
local LocalLibrary = Flow:extend()

local function saveHistory(app, rows)
	if not app.documents:saveHistory(rows) then return nil, "Could not save your watch history." end
	History:replace(rows)
	return true
end

-- A video was opened: it leads the local history, and joins the synced
-- watch events only while the account's preferences say so.
function LocalLibrary:visit(video)
	saveHistory(self.app, History:visited(video))
	if self.app.account().ready and Preferences:current().historyEnabled and video.channelId then
		Synced:remember(video, os.time())
	end
end

function LocalLibrary:clearHistory()
	return saveHistory(self.app, {})
end

-- Entries past their retention leave at launch.
function LocalLibrary:prune()
	if History:needsPruning() then saveHistory(self.app, History:recent()) end
end

function LocalLibrary:toggleBookmark(video)
	local mark = Marks:nextMark(video)
	if not self.app.documents:save(Marks:snapshot(mark)) then return nil, "Could not save your video library." end
	Marks:apply(mark)
	return true
end

return LocalLibrary
