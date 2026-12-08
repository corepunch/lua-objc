local GameCenter = {}
GameCenter.__index = GameCenter

function GameCenter.new(native, leaderboardId)
	return setmetatable({
		native = native,
		leaderboardId = leaderboardId,
		state = native and "checking" or "unavailable",
		total = 0,
		reported = {},
		inFlight = {},
	}, GameCenter)
end

function GameCenter:start()
	if not self.native then return end
	self.native.authenticate(function(state, player)
		self.state, self.player = state, player
		self:submit()
		self:present()
	end)
end

function GameCenter:update(total)
	self.total = total
	self:submit()
end

function GameCenter:submit()
	local player, score = self.player, self.total
	if not player or self.inFlight[player] or score <= (self.reported[player] or 0) then return end
	self.inFlight[player] = true
	self.native.submit(self.leaderboardId, score, function(ok)
		self.inFlight[player] = nil
		if ok then self.reported[player] = score end
		-- A better total may have arrived while GameKit was sending this one.
		-- A failed submission of the current total can be retried on open.
		if self.player == player and self.total > score then self:submit() end
	end)
end

function GameCenter:open(total, onUnavailable)
	self:update(total)
	self.pending = onUnavailable
	self:present()
end

function GameCenter:present()
	if not self.pending or self.state == "checking" then return end
	if self.state == "signIn" and self.native.signIn() then return end
	local onUnavailable = self.pending
	self.pending = nil
	if self.state ~= "authenticated" or not self.native.show(self.leaderboardId) then
		onUnavailable()
	end
end

return GameCenter
