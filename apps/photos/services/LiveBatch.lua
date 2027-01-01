-- One active Live Photo conversion. Keep the immutable selection and append
-- each result once. Relative names survive a change of iOS sandbox path.
local Model = require("apps.photos.helpers.Compression")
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

local function contents(file)
	local data = file:read("a")
	file:close()
	return data
end

-- On launch we only need the staged filenames, not thousands of restored
-- preview objects. Both paths use the same ordering and commit boundaries.
local function decode(data, namesOnly)
	local count, pos = string.unpack("<I4", data)
	local items, copies = {}, {}
	local processed, committed, uncertain = 0, {}, false
	for i = 1, count do
		local id, bytes, width, height, favorite, modified, at = string.unpack(sourceFormat, data, pos)
		pos = at
		if not namesOnly then
			items[i] = {id = id, live = true, width = width, height = height, favorite = favorite == 1,
				bytes = bytes >= 0 and bytes or nil, modified = modified ~= -math.huge and modified or nil}
		end
	end
	while processed < count and pos <= #data do
		local size, name, at = string.unpack("<I8s2", data, pos)
		pos = at
		processed = processed + 1
		assert((size == 0) == (name == ""))
		if size > 0 then
			local item = items[processed]
			table.insert(copies, namesOnly and name or {item = item, id = item.id, bytes = size, name = name})
		end
	end
	-- A write begun without a recorded outcome could already be in Photos.
	-- Never repeat it or offer to delete its originals.
	while pos <= #data do
		local tag, n
		tag, pos = string.unpack("c1", data, pos)
		if tag == "W" then
			assert(not uncertain)
			uncertain = true
		elseif tag == "F" then
			assert(uncertain)
			uncertain = false
		else
			assert(tag == "C" and uncertain)
			n, pos = string.unpack("<I2", data, pos)
			assert(n > 0 and #committed + n <= #copies)
			for _ = 1, n do
				local id
				id, pos = string.unpack("<s2", data, pos)
				assert(id ~= "")
				table.insert(committed, id)
			end
			uncertain = false
		end
	end
	if namesOnly then
		return table.move(copies, #committed + 1, #copies, 1, {})
	end
	return items, copies, processed, committed, uncertain
end

-- A process can exit after the commit is durable but before PhotoKit's
-- callback releases its files. Keep every unconfirmed copy, including a
-- transaction with no recorded outcome. Never prune on a read/parse error.
function LiveBatch:recover()
	local file, _, code = io.open(self.path, "rb")
	if not file then
		if code == 2 then self.photos.pruneStills({}) end -- ENOENT
		return code ~= 2
	end
	local ok, keep = pcall(decode, contents(file), true)
	if ok then self.photos.pruneStills(keep) end
	return true
end

function LiveBatch:read()
	local items, copies
	items, copies, self.processed, self.committed, self.uncertain = decode(contents(assert(io.open(self.path, "rb"))))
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

-- UIKit can suspend a batch when its time allowance expires. Finish the
-- current checkpoint, then hold just the next step until the app is active.
function LiveBatch:beginWork(title, subtitle, completed, total, cancel, redraw)
	local work = {}
	self.work = work
	self.photos.beginLiveWork(title, subtitle, completed, total, function(event)
		if self.work ~= work then return end
		if event == "background" then
			work.background = true
		elseif event == "foreground" and work.background then
			work.background = false
			redraw()
		elseif event == "suspend" then
			work.suspended = true
		elseif event == "resume" then
			local nextStep = work.nextStep
			work.nextStep, work.suspended = nil, false
			if nextStep then nextStep() end
		elseif event == "cancel" then
			cancel()
		end
	end)
end

function LiveBatch:checkpoint(completed, nextStep)
	self.photos.liveProgress(completed)
	if self.work.suspended then self.work.nextStep = nextStep else nextStep() end
end

function LiveBatch:endWork(success)
	if not self.work then return end
	self.work = nil
	self.photos.endLiveWork(success)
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
			progress(advance)
		end)
	end
	advance()
end

return LiveBatch
