-- Movie-wide overlay state and the renderer-facing data contract.
local Overlays = {}
Overlays.__index = Overlays

Overlays.stickers = {
	{id = "sparkles", text = "✨"},
	{id = "heart", text = "❤️"},
	{id = "star", text = "⭐"},
	{id = "fire", text = "🔥"},
	{id = "pin", text = "📍"},
	{id = "clap", text = "👏"},
	{id = "eyes", text = "👀"},
	{id = "party", text = "🎉"},
}
Overlays.limit = 12
Overlays.textLimit = 64
Overlays.moveStep = 0.06
Overlays.sizeStep = 0.015

local function clamp(value, minimum, maximum)
	return math.min(math.max(value, minimum), maximum)
end

function Overlays.cleanText(value)
	local text = (value or ""):gsub("%c", " "):match("^%s*(.-)%s*$")
	if not utf8.len(text) then return "" end
	local after = utf8.offset(text, Overlays.textLimit + 1)
	return after and text:sub(1, after - 1) or text
end

function Overlays.new()
	return setmetatable({items = {}, nextID = 1}, Overlays)
end

function Overlays:add(kind, text)
	if #self.items >= self.limit then return nil end
	local id = self.nextID
	self.nextID = id + 1
	local y = kind == "text" and 0.78 or 0.33
	local offset = ((#self.items % 3) - 1) * 0.1
	local item = {
		id = id, kind = kind, text = text, x = 0.5 + offset, y = y,
		size = kind == "text" and 0.078 or 0.16,
	}
	if #self.items == 0 then item.x = 0.5 end
	table.insert(self.items, item)
	return item
end

function Overlays:get(id)
	for index, item in ipairs(self.items) do
		if item.id == id then return item, index end
	end
end

function Overlays:remove(id)
	local _, index = self:get(id)
	if index then table.remove(self.items, index) end
end

function Overlays.move(item, dx, dy)
	local x, y = clamp(item.x + dx, 0.1, 0.9), clamp(item.y + dy, 0.1, 0.9)
	if x == item.x and y == item.y then return false end
	item.x, item.y = x, y
	return true
end

function Overlays.resize(item, delta)
	local size = clamp(item.size + delta, 0.045, item.kind == "text" and 0.155 or 0.32)
	if size == item.size then return false end
	item.size = size
	return true
end

-- Mirror the player's fit or narrowly bounded fill solely to convert drag
-- translation in points into the same normalized coordinates as the export.
function Overlays.displaySize(width, height, ratio, crop)
	if width <= 0 or height <= 0 then return 0, 0 end
	local fitWidth, fitHeight = math.min(width, height * ratio), math.min(height, width / ratio)
	if crop > 0 and fitWidth * fitHeight >= width * height * (1 - crop) then
		return math.max(width, height * ratio), math.max(height, width / ratio)
	end
	return fitWidth, fitHeight
end

function Overlays:snapshot()
	local snapshot = {}
	for index, item in ipairs(self.items) do
		snapshot[index] = {kind = item.kind, text = item.text, x = item.x, y = item.y, size = item.size}
	end
	return snapshot
end

return Overlays
