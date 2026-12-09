local Model = require("data.model")
local Tabs, Tab = Model:extend("youtubeSearchTabs")
local hiddenVideo = "jNQXAC9IVRw"

function Tabs:open()
	return assert(self:create({query = "", rows = {}}))
end

function Tab:begin(query)
	self.query = query
	self.rows = {}
	self.message = nil
	self.state = "loading"
end

function Tab:finish(rows, message)
	self.rows = {}
	for _, row in ipairs(rows or {}) do
		if row.id ~= hiddenVideo and not row.isShort then table.insert(self.rows, row) end
	end
	self.message = message
	self.state = message and "error" or (#self.rows > 0 and "results" or "empty")
end

return Tabs
