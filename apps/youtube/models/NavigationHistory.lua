local History = {}
History.__index = History

function History.new()
	return setmetatable({past = {}, future = {}}, History)
end

function History:record(entry)
	if not entry then return end
	self.past[#self.past + 1] = entry
	self.future = {}
end

function History:canMove(direction)
	return #(direction == "back" and self.past or self.future) > 0
end

function History:move(direction, current)
	local from, to = self.past, self.future
	if direction == "forward" then from, to = to, from end
	local entry = table.remove(from)
	if entry and current then to[#to + 1] = current end
	return entry
end

return History
