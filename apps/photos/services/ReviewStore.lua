-- The ordered groups only change during a search or after a library edit. A scroll
-- updates the fixed-size header and a tap updates one byte in its own record.
local Store = {}
Store.__index = Store
local cursor, member = "<I4I4f", "<Bs2dd"

function Store.new(path)
	return setmetatable({path = path}, Store)
end

function Store:clear()
	self.offsets = nil
	if self.path then os.remove(self.path) end
end

local function position(anchor)
	if not anchor then return string.pack(cursor, 0, 0, 0) end
	return string.pack(cursor, table.unpack(anchor))
end

local function flags(item, selected)
	return (item.favorite and 2 or 0) + (selected and 1 or 0)
end

function Store:save(review)
	if not self.path or #review.groups == 0 then return self:clear() end
	local temp = self.path .. ".new"
	local file = io.open(temp, "wb")
	if not file then return self:clear() end
	local offsets, at = {}, 0
	local function append(bytes)
		at = at + #bytes
		return file:write(bytes)
	end
	local ok = append(position(review.anchor)) and append(string.pack("<I4I4", review.skipped, #review.groups))
	for _, group in ipairs(review.groups) do
		ok = ok and append(string.pack("<I4", #group))
		for _, m in ipairs(group) do
			offsets[m.id] = at
			ok = ok and append(string.pack(member, flags(m, review.picked[m.id]), m.id, m.date, m.modified or -math.huge))
		end
	end
	-- Only an unfinished search ends with how far it got.
	if review.before then ok = ok and append(string.pack("<d", review.before)) end
	if file:close() and ok and os.rename(temp, self.path) then
		self.offsets = offsets
	else
		os.remove(temp)
		self:clear()
	end
end

local function decode(data)
	local section, item, offset, at = string.unpack(cursor, data)
	local skipped, count, pos = string.unpack("<I4I4", data, at)
	local groups, picked, offsets = {}, {}, {}
	for i = 1, count do
		local length, start = string.unpack("<I4", data, pos)
		assert(length > 1)
		local group = {}
		pos = start
		for j = 1, length do
			local bits, id, date, modified, nextPos = string.unpack(member, data, pos)
			assert(bits <= 3 and not offsets[id])
			offsets[id], pos = pos - 1, nextPos
			if bits & 1 ~= 0 then picked[id] = true end
			group[j] = {id = id, date = date, favorite = bits & 2 ~= 0}
			if modified ~= -math.huge then group[j].modified = modified end
		end
		groups[i] = group
	end
	local before
	if pos <= #data then before, pos = string.unpack("<d", data, pos) end
	assert(pos == #data + 1)
	local anchor
	if groups[section] and groups[section][item] and math.abs(offset) < math.huge then
		anchor = {section, item, offset}
	end
	return {groups = groups, picked = picked, anchor = anchor, skipped = skipped, before = before}, offsets
end

function Store:load()
	local file = self.path and io.open(self.path, "rb")
	if not file then return end
	local data = file:read("a")
	file:close()
	local ok, review, offsets = pcall(decode, data)
	if not ok then return self:clear() end
	self.offsets = offsets
	return review
end

function Store:update(at, bytes)
	if not self.offsets or not at then return end
	local file = io.open(self.path, "r+b")
	if not file then return self:clear() end
	local ok = file:seek("set", at) and file:write(bytes)
	if not file:close() or not ok then self:clear() end
end

function Store:scroll(anchor)
	self:update(0, position(anchor))
end

function Store:pick(item, selected)
	self:update(self.offsets and self.offsets[item.id], string.char(flags(item, selected)))
end

return Store
