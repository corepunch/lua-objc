local Model = require("data.model")
local Dismissals = require("apps.youtube.models.Dismissals")
local History = require("apps.youtube.models.RemoteHistory")

local Preferences = Model:extend("preferences", {
	remote = "private",
	fields = {historyEnabled = "boolean", interests = "string(80)[]"},
})

-- An account has one row; until it is saved the defaults stand for it.
function Preferences:current()
	return self:all()[1] or {historyEnabled = false, interests = {}}
end

-- Turning history personalization off deletes the synced watch events.
function Preferences:save(values)
	if not values.historyEnabled then History:clear() end
	local row = self:all()[1]
	if row then return row:update(values) end
	return self:create(values)
end

-- Interests, dismissed videos and synced history go; subscriptions,
-- ratings and playlists stay.
function Preferences:reset()
	Dismissals:clear()
	return self:save({historyEnabled = false, interests = {}})
end

return Preferences
