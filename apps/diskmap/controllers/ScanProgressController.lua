local ns = require("AppKit")
local xml = require("ui.xml")

local Progress = {}
Progress.__index = Progress

-- The startup window is rendered once. Each completed source updates the
-- same progress bar and the next source's name.
function Progress.new(scan, sources)
	return setmetatable({scan = scan, count = #sources}, Progress)
end

function Progress:fraction()
	local remaining = 0
	for _ in pairs(self.scan.pending) do remaining = remaining + 1 end
	return (self.count - remaining) / self.count
end

function Progress:configuration(close)
	local cfg, refs = xml.renderFile("apps/diskmap/views/layouts/ScanProgress.etlua", {
		fraction = self:fraction(), status = self.scan.status, actions = {close = close},
	}, ns)
	self.refs = refs
	return cfg
end

function Progress:update()
	if not self.refs then return end
	self.refs.scanBar.doubleValue = self:fraction()
	self.refs.scanStatus.text = self.scan.status
end

return Progress
