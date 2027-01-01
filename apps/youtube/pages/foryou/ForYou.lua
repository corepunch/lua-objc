local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Dismissals = require("apps.youtube.models.Dismissals")

-- Recommended videos, without those the account dismissed.
local ForYou = Routes.extend(Videos, {regular = true, queries = {openPreferences = true}})
function ForYou:wanted() return self:libraryKey("recommendations") end
function ForYou:fetch(done)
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
function ForYou:list()
	local rows = {}
	for _, row in ipairs(self.rows) do
		if not Dismissals:find({videoId = row.id}) then table.insert(rows, row) end
	end
	return rows
end
function ForYou:data(state)
	local data = Videos.data(self, state)
	data.videoAction, data.videoActionTitle, data.toolbar = "dismiss", "Not interested", {view = "pages/foryou/Toolbar"}
	for _, row in ipairs(data.rows) do
		data.handlers["dismiss-" .. row.id] = function() Dismissals:dismiss(row.id) end
		data.handlers["context-" .. row.id] = self:menu(data.videoActionTitle, "dismiss-" .. row.id)
	end
	return data
end
function ForYou:openPreferences() self.app.openSettings() end

return {forYou = ForYou}
