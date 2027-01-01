_G.__headless = true
local t = require("TestKit")
local LiveBatch = require("apps.photos.services.LiveBatch")
local path = os.tmpname()
local part, finish, discarded, missing = nil, nil, 0, nil
local retained
local photos = {
	liveDirectory = function() return "/unused" end,
	pruneStills = function(keep) retained = keep end,
	restoreStill = function(name, id)
		if id ~= missing then return "/stills/" .. name end
	end,
	save = function(copies, callback)
		assert(#copies <= 50 and #copies > 0 and not part)
		part, finish = copies, callback
	end,
	discard = function(filename)
		discarded = discarded + 1
		assert(filename == "/stills/" .. discarded .. ".heic")
	end,
}
local function open()
	local batch = LiveBatch.new(photos)
	batch.path = path
	return batch
end
local function recover()
	retained = nil
	return open():recover()
end
local items, total = {}, 5276
for i = 1, total do
	items[i] = {id = "original" .. i, bytes = 5000000 + i, live = true, width = 4032, height = 3024,
		favorite = i % 2 == 0, modified = 1730000000 + i / 1024}
end
items[1].bytes, items[1].modified = nil, nil
local function record(batch, first, last)
	for i = first, last do
		assert(batch:record({bytes = 2000000 + i, path = "/stills/" .. i .. ".heic"}))
	end
end
local job = open()
assert(job:start(items))
record(job, 1, 200)
t.expect(recover())
t.assertEqual(#retained, 200, "a partial conversion keeps all its prepared files")
job = open()
local restored, copies = job:read()
t.assertEqual(#restored, total)
t.assertEqual(job.processed, 200)
t.expect(restored[1].bytes == nil and restored[1].modified == nil)
t.assertEqual(restored[2].modified, items[2].modified)
t.expect(restored[2].favorite and restored[2].live)
t.assertEqual(#copies, 200)
record(job, 201, total)
job = open()
restored, copies = job:read()
t.assertEqual(#copies, total)
t.assertEqual(copies[total].bytes, 2000000 + total)
local result, errorMessage, progress = nil, nil, 0
local function save()
	job:save(copies, function(advance) progress = progress + 1; advance() end, function(ids, err) result, errorMessage = ids, err end)
end
local function commit()
	local ids = {}
	for i, copy in ipairs(part) do
		local index = discarded + i
		assert(copy.id == "original" .. index, "missing or repeated source")
		ids[i] = "copy" .. index
	end
	part = nil
	finish(ids)
end
save()
while discarded < 1000 do commit() end
t.assertEqual(progress, 20)
t.expect(recover())
t.assertEqual(#retained, total - 1000)
t.assertEqual(retained[1], "1001.heic", "the in-flight chunk must survive a restart")
t.assertEqual(retained[#retained], "5276.heic")
local interrupted = open()
interrupted:read()
t.expect(interrupted.uncertain, "an interruption during PhotoKit's transaction blocks blind retries")
part = nil
finish(nil, "disk full")
t.assertEqual(errorMessage, "disk full")
t.assertEqual(discarded, 1000)
t.expect(recover())
t.assertEqual(#retained, 4276, "only confirmed files may be removed after a failed write")
missing = "original1001"
local incomplete = open()
incomplete:read()
t.expect(incomplete.missing)
missing = nil
job = open()
restored, copies = job:read()
t.expect(not job.uncertain and not job.missing)
t.assertEqual(#job.committed, 1000)
t.expect(not copies[1000].path and copies[1001].path, "only unsaved files need staging")
save()
while part do commit() end
t.assertEqual(discarded, total)
t.assertEqual(#result, total)
t.assertEqual(result[total], "copy5276")
t.expect(recover())
t.assertEqual(#retained, 0, "a completed journal needs no staged files")
local complete = open()
complete:read()
t.assertEqual(#complete.committed, total)
t.expect(not complete.uncertain)
assert(complete:clear())
t.expect(not complete:exists())
t.expect(not recover())
t.assertEqual(#retained, 0, "a launch without a journal sweeps orphaned stills")

-- A skipped source has no file and consumes no slot in a commit.
job = open()
assert(job:start({items[1], items[2], items[3]}))
assert(job:record(nil))
record(job, 2, 3)
local function append(bytes)
	local file = assert(io.open(path, "ab"))
	assert(file:write(bytes))
	assert(file:close())
end
append(string.pack("<c1c1I2s2", "W", "C", 1, "saved2"))
t.expect(recover())
t.assertEqual(table.concat(retained), "3.heic")
append("WC")
t.expect(recover() and retained == nil, "a torn commit must not trigger cleanup")
assert(job:clear())
os.exit(t.summary() and 0 or 1)
