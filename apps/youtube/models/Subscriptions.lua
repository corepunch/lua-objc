local Model = require("data.model")
local Groups = require("apps.youtube.models.SubscriptionGroups")

local Subscriptions = Model:extend("subscriptions", {
	remote = "private",
	fields = {channelId = "string(128)"},
	constraints = {
		channelId = function(_, id)
			if type(id) ~= "string" or #id == 0 or #id > 128 or not id:match("^[%w_%-]+$") then
				return "A valid channel ID is required."
			end
		end,
	},
})

function Subscriptions:has(channelId)
	return self:find({channelId = channelId}) ~= nil
end

-- The subscribed channels, each once: two devices can subscribe to the
-- same channel before either has loaded the other's row.
function Subscriptions:channelIds()
	local ids, seen = {}, {}
	for _, row in ipairs(self:all()) do
		if not seen[row.channelId] then
			seen[row.channelId] = true
			table.insert(ids, row.channelId)
		end
	end
	table.sort(ids)
	return ids
end

-- A group lists subscribed channels only, so a channel that is
-- unsubscribed leaves its groups.
function Subscriptions:set(channelId, subscribed)
	local rows = self:select({channelId = channelId})
	if subscribed then
		if rows[1] then return rows[1] end
		return self:create({channelId = channelId})
	end
	for _, row in ipairs(rows) do row:delete() end
	Groups:forget(channelId)
	return true
end

return Subscriptions
