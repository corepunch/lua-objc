local Model = require("data.model")

local Groups = Model:extend("subscription-groups", {
	remote = "private",
	fields = {name = "string(100)", channelIds = "string(128)[]"},
	constraints = {
		name = function(_, name)
			local length = type(name) == "string" and utf8.len(name)
			if not length or length < 1 or length > 100 then return "Enter a name of up to 100 characters." end
		end,
	},
})

function Groups:named()
	return self:select(nil, {order = "name"})
end

-- Removes an unsubscribed channel from every group that lists it.
function Groups:forget(channelId)
	for _, group in ipairs(self:all()) do
		local kept = {}
		for _, id in ipairs(group.channelIds) do
			if id ~= channelId then table.insert(kept, id) end
		end
		if #kept ~= #group.channelIds then group:update({channelIds = kept}) end
	end
end

return Groups
