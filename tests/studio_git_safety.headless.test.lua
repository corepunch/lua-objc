_G.__headless = true
local t = require("TestKit")
local Versions = require("apps.studio.services.Versions")
local Session = require("apps.studio.services.Session")
require("data.model").bind(require("apps.studio.Store")())

local source = {
	["init.lua"] = "return require('Controller')\n",
	["Model.lua"] = "return {}\n",
	["Controller.lua"] = "return {}\n",
	["views/Window.etlua"] = "<Window />\n",
}
local manifest = 'return {\n\tname = "Example",\n\tbundleId = "org.example.app",\n\tappIcon = "paperplane.fill",\n\tprojectIcon = "rocket-sketch",\n\tfiles = {\n'
for path in pairs(source) do manifest = manifest .. '\t\t"' .. path .. '",\n' end
manifest = manifest .. '\t},\n}\n'

local tree = { { path = "project.lua", mode = 33188 }, { path = ".gitignore", mode = 33188 }, { path = "AppIcon.png", mode = 33188 } }
for path in pairs(source) do table.insert(tree, { path = path, mode = 33188 }) end
local current, remote = "a", "b"
local status = {}
local repo
repo = {
	files = function() return { "project.lua", "init.lua", "Model.lua", "Controller.lua", "views/Window.etlua", "AppIcon.png" } end,
	status = function() return status end,
	add = function(_, paths) repo.lastAdded = paths; return true end,
	commit = function(_, message) return string.rep("c", 40) end,
	treeFiles = function(_, revision) return tree end,
	show = function(_, revision, path)
		if path == "project.lua" then return manifest end
		if path == ".gitignore" then return "/data/\n/settings.json\n.DS_Store\n/.lua-objc/\n" end
		if path == "AppIcon.png" then return "icon" end
		return (revision == "HEAD" and source[path] or (remote == "b" and source[path] or nil))
	end,
	compare = function() return { relation = "remote", ahead = 0, behind = 1 } end,
	diffBetween = function() return { { path = "Controller.lua", status = "M" } } end,
	log = function(_, options)
		local id = options.from == "refs/remotes/origin/main" and remote or current
		return { { id = id, shortId = id:sub(1, 7), summary = "Remote edit", author = "Test", time = 1 } }
	end,
	branches = function() return { { name = "main", current = true } } end,
	fastForward = function(_, id) repo.fastForwarded = id; return true end,
}
local versions = setmetatable({ repo = repo }, Versions)

local review = assert(versions:remoteReview("main"))
t.expect(review.valid and review.relation == "remote", "a validated remote project can be reviewed as a fast-forward")
t.assertEqual(review.files[1].oldContent, source["Controller.lua"], "review includes the current source text")
t.assertEqual(review.files[1].newContent, source["Controller.lua"], "review includes the fetched source text")
t.expect(versions:applyRemoteReview(review), "the exact reviewed remote commit can be applied")
t.assertEqual(repo.fastForwarded, "b", "apply uses the reviewed full object ID")

repo.status = function() return { { path = "settings.json", worktree = "untracked" } } end
local blocked, blockReason = versions:record("Checkpoint")
t.expect(not blocked and blockReason:find("unsupported project path", 1, true), "private or unsupported changes are never staged")

repo.status = function() return {} end
local attacked = 'return (function() _G.remoteManifestRan = true; return {} end)()'
manifest = attacked
local rejected = assert(versions:remoteReview("main"))
t.expect(not rejected.valid, "remote manifest must use the literal data format")
t.assertEqual(_G.remoteManifestRan, nil, "remote project metadata is parsed without executing Lua")
manifest = 'return {\n\tname = "Example",\n\tbundleId = "org.example.app",\n\tappIcon = "paperplane.fill",\n\tprojectIcon = "rocket-sketch",\n\tfiles = {\n\t\t"init.lua",\n\t\t"Model.lua",\n\t\t"Controller.lua",\n\t\t"views/Window.etlua",\n\t},\n}\n'
tree = { { path = "project.lua", mode = 33188 }, { path = ".gitignore", mode = 33188 }, { path = "settings.json", mode = 33188 } }
for path in pairs(source) do table.insert(tree, { path = path, mode = 33188 }) end
local private = assert(versions:remoteReview("main"))
t.expect(not private.valid and private.error:find("will not import", 1, true), "remote settings and other private paths are rejected")

local order = {}
local workspaceSource = {}
for path, content in pairs(source) do workspaceSource["demo/playground/" .. path] = content end
local storage = {
	versions = { record = function(_, message) table.insert(order, "checkpoint:" .. message); return false end },
	load = function() return { files = workspaceSource, modelId = "openrouter/free" } end,
	save = function() table.insert(order, "save"); return true end,
	conversation = { load = function() return {} end, save = function() return true end },
	recovery = { load = function() return { nextId = 1, items = {} } end, save = function() return true end },
}
local session = Session.open(storage, workspaceSource, "CheckpointTest")
local nextFiles = {}
for path, content in pairs(workspaceSource) do nextFiles[path] = content end
nextFiles["demo/playground/Controller.lua"] = "return { changed = true }\n"
local saved = assert(session:saveFiles(nextFiles, { changes = { { path = "Controller.lua", content = nextFiles["demo/playground/Controller.lua"] } } }))
t.expect(saved, "assistant edits save after a source checkpoint")
t.assertEqual(order[1], "checkpoint:Before assistant edit", "checkpoint runs before file persistence")
t.assertEqual(order[2], "save", "project write follows the checkpoint")
session.workspace.drafts["demo/playground/Controller.lua"] = "draft"
t.expect(not session:canSwitch(), "branch switching refuses a pending editor draft")
session:deactivate()
t.expect(not session:saveFiles(nextFiles), "a stale session cannot overwrite a newly opened branch")

os.exit(t.summary() and 0 or 1)
