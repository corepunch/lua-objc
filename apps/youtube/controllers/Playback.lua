local etlua = require("etlua")
local YouTube = require("apps.youtube.services.YouTube")

local Playback = {}
Playback.__index = Playback

local UPDATE_INTERVAL = 0.3
local HOST_TEMPLATE = "apps/youtube/views/pages/Embed.etlua"
local hostTemplate

local function document(url, load)
	if not hostTemplate then
		local file <close> = assert(io.open(HOST_TEMPLATE, "r"))
		hostTemplate = assert(etlua.compile(file:read("*a")))
	end
	return hostTemplate({url = url, load = load})
end

local function timeLabel(seconds)
	seconds = math.floor(math.max(seconds, 0))
	if seconds >= 3600 then
		return ("%d:%02d:%02d"):format(seconds // 3600, seconds // 60 % 60, seconds % 60)
	end
	return ("%d:%02d"):format(seconds // 60, seconds % 60)
end

function Playback.new(page, refs, parse, after, isActive, adjustScroll)
	return setmetatable({
		page = page, refs = refs, parse = parse, after = after, isActive = isActive,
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
	self.page:loadHTML(document(url, self.load), origin)
	if self.visible then self:refresh(self.update) end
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
		if not self.isActive() then
			self:showBar(false)
			return
		end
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
		self.after(UPDATE_INTERVAL, function()
			if self.update == update then self:refresh(update) end
		end)
	end)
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
