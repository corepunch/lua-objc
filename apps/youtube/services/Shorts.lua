-- The Shorts feed, kept for ten minutes: the shelves, a shelf's own page and
-- every window read one answer.
local Shorts = {}
Shorts.__index = Shorts

local CACHE_SECONDS = 600

function Shorts.new(api)
	return setmetatable({api = api}, Shorts)
end

function Shorts:_cancel(request)
	if self.request ~= request then return end
	self.request = nil
	if request.cancel then request.cancel() end
end

function Shorts:load(done, early)
	local feed = self.feed
	if feed and os.time() < feed.expires then
		done(feed.rows)
		return
	end
	local request = self.request
	local listener = {done = done, early = early}
	if request then
		request.listeners[listener] = true
		if request.rows and #request.rows > 0 and early then early(request.rows) end
	else
		request = {listeners = {[listener] = true}}
		self.request = request
		request.cancel = self.api:shorts(function(rows, message)
			if self.request ~= request then return end
			self.request = nil
			if rows then
				self.feed = {rows = rows, expires = os.time() + CACHE_SECONDS}
				request.rows = rows
			end
			for current in pairs(request.listeners) do current.done(rows, message) end
		end, function(rows)
			if self.request ~= request then return end
			request.rows = rows
			for current in pairs(request.listeners) do
				if current.early then current.early(rows) end
			end
		end)
	end
	return function()
		request.listeners[listener] = nil
		if not next(request.listeners) then self:_cancel(request) end
	end
end

return Shorts
