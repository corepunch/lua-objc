local Model = require("data.model")
local Clips, Clip = Model:extend("videoClips")

function Clips:ordered()
	return self:select(nil, {order = "position"})
end

function Clips:clear()
	for _, clip in ipairs(self:ordered()) do clip:delete() end
end

function Clips:positionOf(id)
	local position = 0
	for _, clip in ipairs(self:ordered()) do
		if clip.id == id then return position end
		position = position + clip.finish - clip.start
	end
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
			id = id, file = file.file, thumbnail = file.thumbnail, aspectRatio = file.aspectRatio,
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

function Clip:trim(start, finish)
	local minimum = math.min(self.duration, 0.1)
	start = math.max(0, math.min(start, self.duration - minimum))
	finish = math.max(start + minimum, math.min(finish, self.duration))
	self:update({start = start, finish = finish})
end

function Clip:resetTrim()
	self:update({start = 0, finish = self.duration})
end

return Clips
