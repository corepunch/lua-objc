-- The home screen's one-shot effects, over the platform's animations. The
-- route says what appeared on this draw; nothing here repeats or is polled.
local Motion = {}
Motion.__index = Motion

function Motion.new(ns) return setmetatable({ns = ns}, Motion) end

function Motion:count(refs, card)
	local ns = self.ns
	ns.animateByteCount(refs.totalBytes, card.bytes, "", "", 0.52)
	ns.animateByteCount(refs.videoBytes, card.video.bytes, card.video.prefix, card.video.suffix, 0.52)
	ns.animateByteCount(refs.photoBytes, card.photo.bytes, card.photo.prefix, card.photo.suffix, 0.52)
end

-- The scan is complete: its rail becomes the video and photo shares.
function Motion:completed(refs)
	local ns = self.ns
	ns.crossDissolve(refs.storageRail, 0.34)
	if not refs.scanCheck then return end
	ns.animateLayer(refs.scanCheck, "opacity", {fromValue = 0, duration = 0.48, delay = 0.08})
	ns.animateLayer(refs.scanCheck, "scale", {fromValue = 0.5, duration = 0.48, delay = 0.08, damping = 0.72})
end

function Motion:reveal(view)
	self.ns.animateLayer(view, "opacity", {fromValue = 0, duration = 0.4, curve = "easeOut"})
	self.ns.animateLayer(view, "translationY", {fromValue = 10, duration = 0.4, curve = "easeOut"})
end

function Motion:endRefreshing(scroll) self.ns.endRefreshing(scroll) end

return Motion
