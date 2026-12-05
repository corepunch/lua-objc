local Model = require("data.model")
local Clips, Clip = Model:extend("videoClips")

function Clips:ordered()
	return self:select(nil, {order = "position"})
end

function Clips:append(files)
	local tail = self:ordered()
	local position = #tail > 0 and tail[#tail].position or 0
	local ids = self:select(nil, {order = "id desc", limit = 1})
	local id = ids[1] and ids[1].id or 0
	for _, file in ipairs(files) do
		position = position + 1
		id = id + 1
		self:create({
			id = id, file = file.file, name = file.name, thumbnail = file.thumbnail,
			duration = file.duration, start = 0, finish = file.duration, position = position,
		})
	end
end

function Clips:reorder(difference)
	local ordered = self:ordered()
	difference:apply(ordered)
	for position, clip in ipairs(ordered) do
		clip:update({position = position})
	end
end

function Clip:trim(edge, seconds)
	local minimum = math.min(self.duration, 0.1)
	if edge == "start" then
		self:update({start = math.max(0, math.min(seconds, self.finish - minimum))})
	else
		self:update({finish = math.min(self.duration, math.max(seconds, self.start + minimum))})
	end
end

function Clip:resetTrim()
	self:update({start = 0, finish = self.duration})
end

return Clips
