-- Only playback lookups can confirm availability and distinguish Shorts.
-- A changing feed can reprioritize candidates until they enter a request.
-- Published rows keep their position for the lifetime of the load.
local Verified = {}
Verified.__index = Verified

function Verified.new(api, done, early, limit, accept)
	return setmetatable({api = api, done = done, early = early, limit = limit or math.huge,
		seen = {}, rows = {}, accept = accept}, Verified)
end

function Verified:cancel()
	self.stopped = true
	if self.active and self.active.cancel then self.active.cancel() end
end

function Verified:advance()
	if self.stopped or self.active then return end
	local batch = {}
	-- Start with two grid rows. Coalesce arrivals during the lookup.
	local size = math.min(self.limit - #self.rows, self.early and #self.rows == 0 and 6 or 50)
	for _, row in ipairs(self.candidates) do
		if #batch >= size then break end
		if not self.seen[row.id] then
			self.seen[row.id] = true
			table.insert(batch, row)
		end
	end
	if #batch == 0 and self.final then
		self.stopped = true
		if #self.rows == 0 and self.failure then return self.done(nil, self.failure) end
		return self.done(self.rows, nil, self.failure)
	end
	if self.early and #self.rows > (self.published or 0) then
		self.published = #self.rows
		self.early(table.move(self.rows, 1, #self.rows, 1, {}))
	end
	if self.stopped or #batch == 0 then return end
	local request = {}
	self.active = request
	request.cancel = self.api:withPlaybackDetails(batch, function(rows, message)
		if self.stopped or self.active ~= request then return end
		self.active = nil
		self.failure = self.failure or message
		for _, row in ipairs(rows or {}) do
			if not self.accept or self.accept(row) then table.insert(self.rows, row) end
		end
		self:advance()
	end)
end

function Verified:offer(rows, final, message)
	if self.stopped or self.final then return end
	self.candidates, self.final = rows or {}, final
	self.failure = self.failure or message
	self:advance()
end

return Verified
