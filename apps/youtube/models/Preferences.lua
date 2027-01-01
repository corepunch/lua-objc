local Model = require("data.model")
local Categories = require("apps.youtube.helpers.Categories")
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

-- Interests are names of topics (helpers/Categories). Two saved by earlier
-- versions were broader: each stands for the topics it covered.
local BROADER = {
	["Science & Technology"] = {"Science", "Technology"},
	["Film & Animation"] = {"Film", "Animation"},
}

local function names()
	local found = {}
	for _, interest in ipairs(Preferences:current().interests) do
		for _, name in ipairs(BROADER[interest] or {interest}) do found[name] = true end
	end
	return found
end

function Preferences:follows(title) return names()[title] == true end

-- The categories followed, in the order of the Categories page.
function Preferences:followed()
	local found, categories = names(), {}
	for _, category in ipairs(Categories) do
		if found[category.title] then table.insert(categories, category) end
	end
	return categories
end

function Preferences:follow(title, followed)
	local interests = {}
	for _, category in ipairs(Categories) do
		local wanted = self:follows(category.title)
		if category.title == title then wanted = followed end
		if wanted then table.insert(interests, category.title) end
	end
	return self:save({historyEnabled = self:current().historyEnabled, interests = interests})
end

function Preferences:useHistory(enabled)
	return self:save({historyEnabled = enabled, interests = self:current().interests})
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
