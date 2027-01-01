local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Channels = require("apps.youtube.models.Subscriptions")

-- The recent uploads of the channels an account follows.
local Subscriptions = Routes.extend(Videos, {regular = true})
function Subscriptions:wanted() return self:libraryKey(table.concat(Channels:channelIds(), ","), Channels) end
function Subscriptions:fetch(done, early) return self.app.subscriptions:load(done, early) end
function Subscriptions:data(state)
	local data = Videos.data(self, state)
	-- Early rows are on screen while the rest of the feed arrives.
	data.refreshing = self.pending ~= nil and data.state == "results"
	return data
end

return {subscriptions = Subscriptions}
