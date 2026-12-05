local Theme = require("apps.studio.helpers.Theme")
local Controller = {}
Controller.__index = Controller

-- Device settings belong to the window and survive project reloads.
function Controller.new()
	return setmetatable({appearance = "system", zoom = 1, landscape = false}, Controller)
end

function Controller:toggleZoom()
	self.zoom = self.zoom == 1 and 0.75 or 1
end

function Controller:toggleAppearance()
	self.appearance = self.appearance == "dark" and "light" or "dark"
end

function Controller:presentation()
	return {
		device = "iPhone 16", runLabel = "Run", tint = Theme.tint,
		appearance = self.appearance, landscape = self.landscape,
		zoomValue = self.zoom, zoom = self.zoom == 1 and "Fit" or "75%",
	}
end

return Controller
