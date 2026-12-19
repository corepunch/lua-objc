_G.__headless = true
local t = require("TestKit")
local Git = require("Git")

local pipe = assert(io.popen("/usr/bin/mktemp -d /private/tmp/git-merge.XXXXXXXX"))
local root = pipe:read("*l"); pipe:close()
local author = { name = "Lua Studio", email = "studio@example.com" }
local repo = assert(Git.init(root .. "/repo"))
local function write(path, text)
	local file = assert(io.open(root .. "/repo/" .. path, "wb")); file:write(text); file:close()
end
local function read(path)
	local file = assert(io.open(root .. "/repo/" .. path, "rb")); local value = file:read("*a"); file:close(); return value
end
local function commit(message)
	assert(repo:add())
	return assert(repo:commit(message, author))
end

write("shared.txt", "base\n")
write("common.txt", "base common\n")
write("remove-me.txt", "keep or remove\n")
local base = commit("base")
assert(repo:createBranch("remote", base))
assert(repo:checkout("remote"))
write("shared.txt", "remote edit\n")
write("remote.txt", "remote only\n")
os.remove(root .. "/repo/remove-me.txt")
local remote = commit("remote edit")
assert(repo:checkout("main"))
write("shared.txt", "local edit\n")
write("local.txt", "local only\n")
write("remove-me.txt", "local edit\n")
local local_head = commit("local edit")

local preview = assert(repo:mergePreview(local_head, remote))
t.assertEqual(preview.base, base, "preview pins the common ancestor")
t.assertEqual(preview.ours, local_head, "preview returns the pinned local commit")
t.assertEqual(preview.theirs, remote, "preview returns the pinned remote commit")
local conflict
for _, item in ipairs(preview.conflicts) do if item.path == "shared.txt" then conflict = item end end
t.expect(conflict ~= nil, "diverging edits produce a per-path conflict")
t.assertEqual(conflict.base, "base\n", "conflict exposes base bytes")
t.assertEqual(conflict.ours, "local edit\n", "conflict exposes local bytes")
t.assertEqual(conflict.theirs, "remote edit\n", "conflict exposes remote bytes")
local delete_conflict
for _, item in ipairs(preview.conflicts) do if item.path == "remove-me.txt" then delete_conflict = item end end
t.expect(delete_conflict and delete_conflict.theirsDeleted and not delete_conflict.oursDeleted,
	"delete-versus-edit conflict exposes the deletion side")
local clean = {}
for _, item in ipairs(preview.files) do clean[item.path] = item end
t.assertEqual(clean["remote.txt"].status, "A", "clean remote additions appear in preview")
t.assertEqual(clean["remote.txt"].content, "remote only\n", "clean merge bytes are returned")
t.assertEqual(read("shared.txt"), "local edit\n", "preview does not write conflict markers or files")

local incomplete, incomplete_error = repo:commitMerge(local_head, remote, "merge", {}, author)
t.expect(incomplete == nil and incomplete_error:find("Every merge conflict", 1, true), "incomplete resolutions are rejected")
t.assertEqual(repo:head().id, local_head, "incomplete resolution does not move HEAD")
local merged = assert(repo:commitMerge(local_head, remote, "reviewed merge", {
	["shared.txt"] = { content = "accepted resolution\n" },
	["remove-me.txt"] = "delete",
}, author))
t.assertEqual(read("shared.txt"), "accepted resolution\n", "accepted resolution is checked out")
t.assertEqual(read("remote.txt"), "remote only\n", "clean remote change is checked out")
t.assertEqual(read("local.txt"), "local only\n", "local history remains in merge")
t.expect(io.open(root .. "/repo/remove-me.txt") == nil, "delete resolution removes the selected conflict path")
t.assertEqual(repo:compare(merged, local_head).relation, "local", "merge commit retains local history")
t.assertEqual(repo:compare(merged, remote).relation, "local", "merge commit retains remote history")

assert(repo:checkout("main"))
local stale_preview = assert(repo:mergePreview(local_head, remote))
write("stale.txt", "advance head\n")
local advanced = commit("advance after preview")
local stale, stale_error = repo:commitMerge(stale_preview.ours, stale_preview.theirs, "stale", {
	["shared.txt"] = "ours",
}, author)
t.expect(stale == nil and stale_error:find("stale", 1, true), "stale merge acceptance is cancelled")
t.assertEqual(repo:head().id, advanced, "stale cancellation preserves the newer HEAD")
t.expect(read("shared.txt") == "accepted resolution\n", "stale cancellation preserves worktree files")

local dirty_preview = assert(repo:mergePreview(advanced, remote))
write("untracked.txt", "keep me\n")
local dirty, dirty_error = repo:commitMerge(dirty_preview.ours, dirty_preview.theirs, "dirty", {
	["shared.txt"] = "theirs",
}, author)
t.expect(dirty == nil and dirty_error:find("local changes", 1, true), "dirty worktrees block merge commits")
t.assertEqual(read("untracked.txt"), "keep me\n", "dirty guard preserves untracked files")
t.assertEqual(repo:head().id, advanced, "dirty guard leaves branch unchanged")

repo:close()
os.execute("/bin/rm -rf " .. root)
os.exit(t.summary() and 0 or 1)
