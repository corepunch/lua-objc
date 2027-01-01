local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")

-- A list of videos the app already holds: asked from a model or the window
-- on every request; nothing is fetched.
local Listed = Routes.extend(Route, {view = "pages/shared/Videos"})

function Listed:listed(rows, state)
	local app = self.app
	local handlers = {}
	for _, row in ipairs(rows) do
		handlers["play-" .. row.id] = function(_, _, commandClick) app.play(row, rows, commandClick) end
	end
	return {state = #rows > 0 and "results" or "empty", rows = rows, failure = state.error, handlers = handlers}
end

return Listed
