local Routes = require("data.routes")
local Listed = require("apps.youtube.pages.ListRoute")

-- /suggested/<video>: the videos suggested beside one this window played.
local Suggested = Routes.extend(Listed, {})

function Suggested:focus(params) self.args = params end
function Suggested:location() return self.args end
function Suggested:data(state)
	return self:listed(self.app.suggestions(self.args.video), state)
end

return {suggested = Suggested}
