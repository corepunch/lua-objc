local Flow = require("data.flow")
local Routes = require("data.routes")
local Channels = require("apps.youtube.models.Subscriptions")
local Groups = require("apps.youtube.models.SubscriptionGroups")

-- Editing a subscription group, from the Channels page and from the group's
-- own: its name and which subscribed channels it lists.
local Editing = Flow:extend()

-- Opens the sheet. A group lists channel IDs; YouTube names them first. The
-- sheet posts to the page's `saveGroup`.
function Editing:edit(group)
	local app = self.app
	app.api:channels(Channels:channelIds(), function(channels, message)
		if not channels then return app.alert({title = "Could not load your channels", message = message}) end
		app.editGroup(group, channels, "saveGroup")
	end)
end

function Editing:save(id, name, channelIds)
	local group = Routes.assert(Groups:find(id), "This subscription group no longer exists.")
	Routes.assert(group:update({name = name, channelIds = channelIds}))
end

return Editing
