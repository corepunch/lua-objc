local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local Cards = require("apps.youtube.pages.TopicCards")
local Preferences = require("apps.youtube.models.Preferences")

-- What Home recommends from: the topics a person follows, each pictured by
-- its newest videos, and whether what they watch counts too. Each choice is
-- saved as it is made.
local Interests = Routes.extend(Route, {view = "pages/interests/Interests"})

function Interests:init() self.cards = Cards.new(self.app) end
function Interests:focus(_, restoring)
	if not restoring then self.cards:start() end
end
function Interests:deactivate() self.cards:cancel() end
function Interests:more() self.cards:more() end

function Interests:data(state)
	local generation, status, message = self:library()
	if not generation then return {state = status, message = message} end
	local handlers = {}
	return {state = "results", failure = state.error, cards = self.cards:data(handlers),
		historyEnabled = Preferences:current().historyEnabled, handlers = handlers}
end

function Interests:setHistory(enabled)
	if not self:library() then return end
	Routes.assert(Preferences:useHistory(enabled))
end

function Interests:resetInterests()
	if not self:library() then return end
	if self.app.confirm({title = "Reset Recommendations?", confirm = "Reset",
		message = "Clears the topics you follow, dismissed videos and synced watch history. Subscriptions, ratings and playlists stay."}) then
		Routes.assert(Preferences:reset())
	end
end

return {interests = Interests}
