local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")

-- A page of shelves: each heading opens the shelf's own page.
local Shelved = Routes.extend(Videos, {view = "pages/shared/Shelves"})

function Shelved:shelves(state, sections, open)
	local data = Videos.data(self, state)
	data.sections = data.state == "results" and sections or {}
	if data.state == "results" and #data.sections == 0 then data.state = "empty" end
	for _, section in ipairs(data.sections) do
		data.handlers["category-" .. section.slug] = function() open(section) end
	end
	return data
end

return Shelved
