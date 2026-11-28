local xml = require("ui.xml")
local resources

local Words = {}

function Words.load()
	if not resources then resources = xml.loadResources("apps/adventure-arena/resources.xml") end
	return resources
end

return Words
