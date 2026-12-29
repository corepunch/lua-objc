-- One active Live Photo conversion. Keep the immutable selection and append
-- each result once. Relative names survive a change of iOS sandbox path.
local Model = require("apps.photos.models.Compression")
local LiveBatch = {}
LiveBatch.__index = LiveBatch
local chunkSize = 50
local sourceFormat = "<s2i8I4I4Bd"

local function write(path, mode, bytes)
	local file, err = io.open(path, mode)
	if not file then return nil, err end
	local ok, message = file:write(bytes)
	local closed, failure = file:close()
	return ok and closed, message or failure
end

function LiveBatch.new(photos)
	local directory, err = photos.liveDirectory()
	if not directory then return nil, err end
	return setmetatable({photos = photos, path = directory .. "/conversion", committed = {}, processed = 0}, LiveBatch)
end

function LiveBatch:exists()
	local file = io.open(self.path, "rb")
	if file then file:close(); return true end
	return false
end

function LiveBatch:start(items)
	local records = {string.pack("<I4", #items)}
	for _, item in ipairs(items) do
		table.insert(records, string.pack(sourceFormat, item.id, item.bytes or -1, item.width or 0, item.height or 0,
			item.favorite and 1 or 0, item.modified or -math.huge))
	end
	local temp = self.path .. ".new"
	local ok, err = write(temp, "wb", table.concat(records))
	if ok then ok, err = os.rename(temp, self.path) end
	if not ok then os.remove(temp) end
	return ok, err
end

function LiveBatch:record(copy)
	local name = copy and copy.path:match("[^/]+$") or ""
	local ok, err = write(self.path, "ab", string.pack("<I8s2", copy and copy.bytes or 0, name))
	if ok then self.processed = self.processed + 1 end
	return ok, err
end

function LiveBatch:read()
	local file = assert(io.open(self.path, "rb"))
	local data = file:read("a")
	file:close()
	local count, pos = string.unpack("<I4", data)
	local items, copies = {}, {}
	for i = 1, count do
		local id, bytes, width, height, favorite, modified, at = string.unpack(sourceFormat, data, pos)
		pos = at
		items[i] = {id = id, live = true, width = width, height = height, favorite = favorite == 1,
			bytes = bytes >= 0 and bytes or nil, modified = modified ~= -math.huge and modified or nil}
	end
	while self.processed < count and pos <= #data do
		local size, name, at = string.unpack("<I8s2", data, pos)
		pos = at
		self.processed = self.processed + 1
		if size > 0 then
			local item = items[self.processed]
			table.insert(copies, {item = item, id = item.id, bytes = size, name = name})
		end
	end
	-- A write begun without a recorded outcome could already be in Photos.
	-- Never repeat it or offer to delete its originals.
	while pos <= #data do
		local tag, n
		tag, pos = string.unpack("c1", data, pos)
		if tag == "W" then
			self.uncertain = true
		elseif tag == "F" then
			self.uncertain = false
		else
			assert(tag == "C" and self.uncertain)
			n, pos = string.unpack("<I2", data, pos)
			for _ = 1, n do
				local id
				id, pos = string.unpack("<s2", data, pos)
				table.insert(self.committed, id)
			end
			self.uncertain = false
		end
	end
	for i, copy in ipairs(copies) do
		if i > #self.committed then
			copy.path = self.photos.restoreStill(copy.name, copy.id, copy.bytes)
			if not copy.path then self.missing = true end
		end
		copy.name = nil
	end
	return items, copies
end

function LiveBatch:clear()
	return os.remove(self.path)
end

function LiveBatch:discard()
	local valid, items, copies = pcall(self.read, self)
	if not valid then return nil, items end
	local ok, err = self:clear()
	if not ok then return nil, err end
	for _, copy in ipairs(copies) do
		if copy.path then self.photos.discard(copy.path) end
	end
	return true
end

-- Keep PhotoKit transactions small. A definite failure retries only the
-- remaining suffix. Commit its identifiers before releasing any staged files.
function LiveBatch:save(copies, progress, finish)
	local saved = self.committed
	local function advance()
		local part = {}
		for i = #saved + 1, math.min(#saved + chunkSize, #copies) do table.insert(part, copies[i]) end
		local ok, err = write(self.path, "ab", "W")
		if not ok then return finish(nil, err) end
		self.photos.save(part, function(ids, failure)
			if not ids or #ids == 0 then
				local recorded, message = write(self.path, "ab", "F")
				if not recorded then self.uncertain = true end
				return finish(nil, message or failure)
			end
			if not Model.savedMatches(part, ids) then
				self.uncertain = true
				return finish(nil, failure)
			end
			local record = {string.pack("<c1I2", "C", #ids)}
			for _, id in ipairs(ids) do table.insert(record, string.pack("<s2", id)) end
			local committed, message = write(self.path, "ab", table.concat(record))
			if not committed then
				self.uncertain = true
				return finish(nil, message)
			end
			for i, id in ipairs(ids) do
				table.insert(saved, id)
				self.photos.discard(part[i].path)
				part[i].path = nil
			end
			if #saved == #copies then return finish(saved) end
			progress()
			advance()
		end)
	end
	advance()
end

return LiveBatch
