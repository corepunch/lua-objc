local Model = require("data.model")
local Paths = require("apps.diskmap.helpers.Paths")
local Queue = Model:extend("cleanupQueue")

function Queue:at(path) return path and self:find({queuePath = Paths.normalize(path)}) or nil end
function Queue:running() return Model.db.cleaning == true end
function Queue:setRunning(value) Model.db.cleaning = value end

-- One operation per path. An enclosing item and its child cannot both be
-- queued because one operation could change or remove the other's target.
function Queue:canAdd(path)
	local key = Paths.normalize(path)
	for _, item in ipairs(self:all()) do
		if key ~= item.queuePath and (Paths.within(key, item.queuePath) or Paths.within(item.queuePath, key)) then
			return false
		end
	end
	return true
end

function Queue:add(row, identity)
	local path = Paths.normalize(row.path)
	if self:at(row.path) then return false end
	if not self:canAdd(row.path) then return false end
	local entry = {}
	for key, value in pairs(row) do entry[key] = value end
	entry.queuePath, entry.identity = path, identity
	assert(self:create(entry))
	return true
end

function Queue:unqueue(id)
	local item = self:find(id)
	if item then item:delete(); return true end
	return false
end

return Queue
