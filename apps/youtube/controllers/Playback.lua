local xml = require("ui.xml")
local YouTube = require("apps.youtube.services.YouTube")

local Playback = {}
Playback.__index = Playback

local UPDATE_INTERVAL = 0.3
local HOST_TEMPLATE = "apps/youtube/views/pages/Embed.etlua"
local function timeLabel(seconds)
	seconds = math.floor(math.max(seconds, 0))
	if seconds >= 3600 then
		return ("%d:%02d:%02d"):format(seconds // 3600, seconds // 60 % 60, seconds % 60)
	end
	return ("%d:%02d"):format(seconds // 60, seconds % 60)
end

function Playback.new(page, refs, parse, after, adjustScroll)
	return setmetatable({
		page = page, refs = refs, parse = parse, after = after,
		adjustScroll = adjustScroll, load = 0, update = 0,
	}, Playback)
end

function Playback:open(id, start, autoplay)
	self.id = id
	self.load = self.load + 1
	self.update = self.update + 1
	self.switching = false
	self.ready = false
	self.refs.seek.enabled = false
	self.refs.seek.doubleValue = 0
	self.refs.playPause.enabled = false
	self.refs.playbackTime.stringValue = "–:––"
	local visible = self.adjustScroll()
	local url, origin = YouTube.embed(id, {start = start, standard = self.standard, autoplay = autoplay and visible ~= false})
	local document = xml.describeFile(HOST_TEMPLATE, {url = url, load = self.load})
	self.page:loadHTML(document.source, origin)
end

function Playback:snapshot(done)
	local load = self.load
	self.page:evaluateJavaScript("window.videoBrowserState?.()", function(result)
		if self.closed or load ~= self.load then return end
		local ok, state = pcall(self.parse, result or "")
		done(ok and type(state) == "table" and state.load == load and state or nil)
	end)
end

function Playback:refresh(update)
	self:snapshot(function(state)
		if self.update ~= update then return end
		if state then
			self.ready = state.ready and not state.error
			local duration = math.max(tonumber(state.duration) or 0, 0)
			local time = math.max(tonumber(state.time) or 0, 0)
			self.refs.playPause.enabled = self.ready
			self.refs.seek.enabled = self.ready and duration > 0
			if not self.refs.seek.tracking then
				self.refs.seek.maxValue = math.max(duration, 1)
				self.refs.seek.doubleValue = math.min(time, duration)
			end
			local label = timeLabel(time) .. (duration > 0 and (" / " .. timeLabel(duration)) or "")
			if self.refs.playbackTime.stringValue ~= label then self.refs.playbackTime.stringValue = label end
		end
		if not state or not self.ready or state.hidden or state.state ~= 1 then return end
		self.after(UPDATE_INTERVAL, function()
			if self.update == update then self:refresh(update) end
		end)
	end)
end

-- YouTube signals readiness, play, pause and failure. Only a visible clock
-- on a playing video needs another sample between those events.
function Playback:changed(load)
	if self.closed or not self.visible or tonumber(load) ~= self.load then return end
	self.update = self.update + 1
	self:refresh(self.update)
end

function Playback:showBar(show)
	show = show and not self.standard or false
	if self.visible == show then return end
	self.visible = show
	self.refs.playbackBar.hidden = not show
	self.update = self.update + 1
	if show then self:refresh(self.update) end
end

function Playback:hover(inside)
	self.hovered = inside
	self:showBar(inside or self.pinned)
end

function Playback:togglePinned()
	self.pinned = not self.pinned
	self:showBar(self.hovered or self.pinned)
end

function Playback:toggleStandard()
	if self.switching or not self.id then return end
	self.switching = true
	self:snapshot(function(state)
		self.switching = false
		self.standard = not self.standard
		self:showBar(self.hovered or self.pinned)
		local playing = state and (state.state == 1 or state.state == 3)
		self:open(self.id, state and state.time, playing)
	end)
end

function Playback:toggle()
	if self.ready then self.page:evaluateJavaScript("window.videoBrowserToggle?.()") end
end

function Playback:seek(seconds)
	if self.ready then self.page:evaluateJavaScript(("window.videoBrowserSeek?.(%s)"):format(math.floor(seconds))) end
end

function Playback:close()
	self.closed = true
	self.update = self.update + 1
end

return Playback
