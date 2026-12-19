_G.__headless = true
local t = require("TestKit")
local Git = require("Git")
local bridge = require("AppKitNative")
local ns = require("ns")
local Workspace = require("apps.studio.services.Workspace")
require("data.model").bind(require("apps.studio.Store")())
local pipe = assert(io.popen("/usr/bin/mktemp -d /private/tmp/studio-git-e2e.XXXXXXXX"))
local root = pipe:read("*l"); pipe:close()

local function cleanup()
	if root then os.execute("/bin/rm -rf '" .. root .. "'") end
end

local function run()

local function read(path)
	local file = io.open(path, "rb")
	if not file then return nil end
	local content = file:read("a"); file:close()
	return content
end

local function write(path, content)
	local folder = (root .. "/" .. path):match("^(.*)/")
	local ok = os.execute("/bin/mkdir -p '" .. folder .. "'")
	if ok ~= true and ok ~= 0 then return nil, "cannot create " .. folder end
	local file, err = io.open(root .. "/" .. path, "wb")
	if not file then return nil, err end
	file:write(content); file:close()
	return true
end

local documentNS = {
	_documentRead = function(path) return read(root .. "/" .. path) end,
	_documentWrite = write,
	_documentWriteData = write,
	_documentRemove = function(path)
		local ok = os.execute("/bin/rm -rf '" .. root .. "/" .. path .. "'")
		return ok == true or ok == 0
	end,
	_documentExists = function(path) return os.rename(root .. "/" .. path, root .. "/" .. path) ~= nil end,
	_documentPath = function(path) return root .. "/" .. path end,
	_readFile = read,
	_jsonEncode = ns._jsonEncode,
	json_parse = ns.json_parse,
}

local source = {
	["init.lua"] = 'return require("demo.playground.Controller")\n',
	["Model.lua"] = "return { value = 1 }\n",
	["Controller.lua"] = 'local Model = require("demo.playground.Model")\nreturn { model = Model }\n',
	["views/pages/Main.etlua"] = '<Label text="Synced project" />\n',
}
local metadata = { name = "Shared Project", bundleId = "org.example.shared", appIcon = "paperplane.fill", projectIcon = "rocket-sketch" }
local owner = Workspace.create(documentNS, Git, "OwnerProject", metadata, source)
local ownerVersions = owner.versions
local ownerRepo = ownerVersions.repo
local initial = ownerRepo:head().id
t.expect(initial ~= nil, "Workspace.create records its generated project metadata and source")
t.assertEqual(ownerRepo:show("HEAD", "project.lua") ~= nil, true, "the metadata manifest is part of the initial commit")
local localValid, localValidationError = ownerVersions:validateLocalTree("HEAD")
t.expect(localValid, "an actual Studio-generated project passes source-only tree validation: " .. tostring(localValidationError))

local bare = assert(Git.init(root .. "/origin", { bare = true }))
t.expect(ownerRepo:setRemote("origin", "file://" .. root .. "/origin", "main"), "the local project links to a branch-targeted bare remote")
local done, pushed, pushError
local function pushedCallback(ok, err) done, pushed, pushError = true, ok, err end
local function wait()
	for _ = 1, 200 do
		if done then break end
		bridge._runLoopTick(0.005)
	end
	t.expect(done, "libgit2 transfer completes on the main run loop")
end
local transfer = assert(ownerRepo:push("origin", {}, pushedCallback))
wait()
t.expect(pushed, pushError or "the Studio project pushes to the selected remote branch")
t.assertEqual(bare:head().id, initial, "the bare remote receives the Studio commit history")
t.assertEqual(bare:show("HEAD", "project.lua"), ownerRepo:show("HEAD", "project.lua"), "the remote has the generated project metadata")

local function readBundled(path)
	if path == "apps/studio/Documents/projects.json" then return "[]" end
	local file = io.open(path, "rb")
	if not file then return nil end
	local content = file:read("a"); file:close(); return content
end
local Catalog = require("apps.studio.services.Catalog")
local catalog = Catalog.new(documentNS, Git, readBundled)
local cloneReview, cloneError
done = false
local reviewCancel = catalog:reviewClone("file://" .. root .. "/origin", "main", nil, function(value, err)
	done, cloneReview, cloneError = true, value, err
end)
wait()
t.expect(cloneReview and cloneReview.valid, cloneError or "an existing Luapp branch passes clone review")
t.assertEqual(cloneReview.remoteId, initial, "clone review pins the source branch commit")
local projectNames = ns.json_parse(read(root .. "/projects.json"))
local importedBeforeApproval = false
for _, name in ipairs(projectNames) do if name == "ImportedProject" then importedBeforeApproval = true end end
t.expect(not importedBeforeApproval, "reviewing a source does not register a local project")
t.expect(cloneReview.files[1].content ~= nil, "clone review exposes inspectable source bytes")
local cloned, cloneResultError
done = false
local cloneCancel = catalog:clone(cloneReview, "ImportedProject", function(value, err)
	done, cloned, cloneResultError = true, value, err
end)
wait()
t.expect(cloned ~= nil, cloneResultError or "approval clones the pinned source into a separate project")
if cloned then
	t.assertEqual(cloned.workspace.versions.repo:head().id, initial, "the imported project keeps the remote commit as HEAD")
	t.assertEqual(cloned.workspace.versions.repo:head().branch, "main", "the imported project checks out the selected branch")
	t.assertEqual(cloned.workspace.versions.repo:remotes()[1].url, "file://" .. root .. "/origin", "the imported project keeps its source remote")
	cloned.workspace.versions:close()
	local reopenedClone = catalog:open("ImportedProject")
	t.assertEqual(reopenedClone.storage.load().files["demo/playground/Model.lua"], source["Model.lua"],
		"the cloned project reopens with its reviewed source list")
	t.assertEqual(reopenedClone.storage.load().files["demo/playground/Controller.lua"], source["Controller.lua"],
		"the cloned project preserves Studio's demo.playground module namespace")
	t.assertEqual(reopenedClone.versions:log(10)[1].id, initial, "reopening the clone preserves source history")
	reopenedClone.versions:close()
end
if not cloneReview and type(reviewCancel) == "function" then reviewCancel() end
if type(cloneCancel) == "function" and not cloned then cloneCancel() end

local cancelledReview
done = false
catalog:reviewClone("file://" .. root .. "/origin", "main", nil, function(value, err)
	done, cancelledReview, cloneError = true, value, err
end)
wait()
t.expect(cancelledReview ~= nil, cloneError or "a second review can be cancelled cleanly")
local reviewFolder = cancelledReview and cancelledReview._projectFolder
if cancelledReview then cancelledReview.cancel() end
t.expect(reviewFolder and not os.rename(root .. "/" .. reviewFolder, root .. "/" .. reviewFolder),
	"cancelling a source review removes its temporary repository")
local duplicateReview
done = false
catalog:reviewClone("file://" .. root .. "/origin", "main", nil, function(value, err)
	done, duplicateReview, cloneError = true, value, err
end)
wait()
local duplicateResult, duplicateError
catalog:clone(duplicateReview, "ImportedProject", function(value, err) duplicateResult, duplicateError = value, err end)
t.expect(not duplicateResult and type(duplicateError) == "string" and duplicateError:find("already exists", 1, true), "duplicate project names are rejected")
t.expect(read(root .. "/ImportedProject/project.lua") ~= nil, "duplicate clone attempts preserve the existing project")

local receiverSource = {}
for path, content in pairs(source) do receiverSource[path] = content end
receiverSource["Controller.lua"] = "return { receiver = true }\n"
local receiver = Workspace.create(documentNS, Git, "ReceiverProject", metadata, receiverSource)
local receiverVersions, receiverRepo = receiver.versions, receiver.versions.repo
t.expect(receiverRepo:setRemote("origin", "file://" .. root .. "/origin", "main"), "another generated project can attach to the same remote")
local fetched, fetchError
done = false
transfer = assert(receiverRepo:fetch("origin", "main", {}, function(ok, err) done, fetched, fetchError = true, ok, err end))
wait()
t.expect(fetched, fetchError or "the receiver fetches the source branch")
local review = assert(receiverVersions:remoteReview("main"))
t.expect(review.valid and review.relation == "unrelated", "the fetched tree is validated and its unrelated history is identified: " .. tostring(review.error or review.relation))
t.assertEqual(review.remoteId, initial, "the review pins the fetched full object id")
local kept, keepError = receiverVersions:preserveRemoteBranch(review, "github-main")
t.expect(kept, keepError or "a named local branch can preserve the reviewed remote history")
t.assertEqual(receiverRepo:head().branch, "github-main", "the preserved branch checks out the pinned remote commit")
t.assertEqual(receiverRepo:show("HEAD", "Model.lua"), source["Model.lua"], "the preserved branch materializes validated Studio source")

local loaded = receiver.storage.load()
loaded.files["demo/playground/Model.lua"] = "return { value = 2, fromGitHub = true }\n"
t.expect(receiver.storage.save(loaded), "the receiver can save a real source edit through Workspace storage")
local remoteEdit = assert(receiverVersions:record("Remote source edit"))
done = false
t.expect(receiverRepo:push("origin", {}, "main", function(ok, err) done, pushed, pushError = true, ok, err end), "the preserved branch publishes to the selected remote branch")
wait()
t.expect(pushed, pushError or "the named destination accepts a fast-forward update")
t.assertEqual(bare:head().id, remoteEdit, "branch-targeted push updates main without changing the branch source")

done = false
transfer = assert(ownerRepo:fetch("origin", "main", {}, function(ok, err) done, fetched, fetchError = true, ok, err end))
wait()
t.expect(fetched, fetchError or "the owner fetches the remote edit")
review = assert(ownerVersions:remoteReview("main"))
t.expect(review.valid and review.relation == "remote", "the owner can review a validated fast-forward")
t.assertEqual(review.remoteId, remoteEdit, "the reviewed remote id matches the branch tip")
t.assertEqual(review.files[1].newContent, "return { value = 2, fromGitHub = true }\n", "review shows the remote source bytes")
t.expect(ownerVersions:applyRemoteReview(review), "the exact reviewed remote revision applies as a fast-forward")
t.assertEqual(ownerRepo:head().id, remoteEdit, "applying the review advances the checked-out project branch")

ownerVersions:close()
local synced = Workspace.open(documentNS, read, Git, "OwnerProject")
local actual = synced.storage.load()
t.assertEqual(actual.files["demo/playground/Model.lua"], "return { value = 2, fromGitHub = true }\n",
	"reopened Studio Workspace reads the synced edit from its project files")

local Session = require("apps.studio.services.Session")
local session = Session.open(synced.storage, actual, "OwnerProject")
local edited = {}
for path, content in pairs(session.workspace.files) do edited[path] = content end
edited["demo/playground/Model.lua"] = "return { value = 3, agent = true }\n"
t.expect(session:saveFiles(edited, { changes = { { path = "Model.lua", content = edited["demo/playground/Model.lua"] } } }),
	"assistant source edits save through the real Studio Session")
local history = assert(synced.versions:log(10))
t.assertEqual(history[1].id, remoteEdit, "Session leaves the exact synced tip as the checkpoint before applying agent edits")
local agentCommit = assert(synced.versions:record("Agent source edit"))
t.assertEqual(synced.versions:inspect(agentCommit).files[1].newContent, edited["demo/playground/Model.lua"], "history inspection reads checkpoint content")
local restored = assert(synced.versions:restoreSource(initial, synced.storage, session.workspace.files, session.workspace.modelId))
t.expect(restored ~= nil, "a Studio checkpoint can restore the original generated source")
t.assertEqual(synced.storage.load().files["demo/playground/Model.lua"], source["Model.lua"], "restoring history writes the selected source into Workspace storage")
t.assertEqual(synced.versions:log(10)[1].summary, "Restore " .. initial:sub(1, 7), "restore creates a new history entry and retains later commits")

local receiverFiles = receiver.storage.load()
receiverFiles.files["demo/playground/Model.lua"] = "return { value = 4, remote = true }\n"
receiverFiles.files["demo/playground/Controller.lua"] = "return { receiver = true, remote = true }\n"
t.expect(receiver.storage.save(receiverFiles), "the remote side saves a second set of source edits")
local divergentRemote = assert(receiverVersions:record("Divergent remote edits"))
done = false
t.expect(receiverRepo:push("origin", {}, "main", function(ok, err) done, pushed, pushError = true, ok, err end),
	"the remote side publishes its divergent commit")
wait()
t.expect(pushed, pushError or "the remote side advances its source branch")
done = false
t.expect(synced.versions.repo:fetch("origin", "main", {}, function(ok, err) done, fetched, fetchError = true, ok, err end),
	"the local project fetches the divergent source branch")
wait()
t.expect(fetched, fetchError or "the local project fetched the remote branch")
local mergeReview = assert(synced.versions:mergeReview("main"))
t.assertEqual(mergeReview.theirsOid, divergentRemote, "merge review pins the remote parent")
local conflictFound, autoMergeFound = false, false
for _, item in ipairs(mergeReview.conflicts) do if item.path == "Model.lua" then conflictFound = true end end
for _, item in ipairs(mergeReview.files) do if item.path == "Controller.lua" and not item.conflict then autoMergeFound = true end end
t.expect(conflictFound, "overlapping source edits need a per-path choice")
t.expect(autoMergeFound, "nonconflicting source edits are combined in the preview")
local mergeCommit = assert(synced.versions:applyMerge(mergeReview, { ["Model.lua"] = "ours" }))
t.expect(mergeCommit ~= nil, "explicit resolution creates a real merge commit")
local mergeHead = synced.versions.repo:head().id
t.assertEqual(synced.versions.repo:compare(mergeHead, remoteEdit).relation, "local", "the merge retains the previous remote ancestry")
t.assertEqual(synced.versions.repo:compare(mergeHead, divergentRemote).relation, "local", "the merge retains the second remote parent")
local mergedWorkspace = Workspace.open(documentNS, read, Git, "OwnerProject")
t.assertEqual(mergedWorkspace.storage.load().files["demo/playground/Model.lua"], source["Model.lua"],
	"the selected local conflict resolution is written into the project")
t.assertEqual(mergedWorkspace.storage.load().files["demo/playground/Controller.lua"], "return { receiver = true, remote = true }\n",
	"the clean remote file change is merged automatically")
done = false
t.expect(mergedWorkspace.versions.repo:push("origin", {}, "main", function(ok, err) done, pushed, pushError = true, ok, err end),
	"the two-parent merge can be pushed to a fast-forward destination")
wait()
t.expect(pushed, pushError or "the merge publishes without force pushing")
t.assertEqual(bare:head().id, mergeHead, "the bare remote receives the two-parent merge commit")
local staleReview
done = false
catalog:reviewClone("file://" .. root .. "/origin", "main", nil, function(value, err)
	done, staleReview, cloneError = true, value, err
end)
wait()
t.assertEqual(staleReview.remoteId, mergeHead, "the second clone review pins the current merged tip")
local latestFiles = mergedWorkspace.storage.load()
latestFiles.files["demo/playground/Controller.lua"] = "return { publishedAfterReview = true }\n"
t.expect(mergedWorkspace.storage.save(latestFiles), "the source branch can advance after a clone review")
local latestCommit = assert(mergedWorkspace.versions:record("Advance after clone review"))
done = false
t.expect(mergedWorkspace.versions.repo:push("origin", {}, "main", function(ok, err) done, pushed, pushError = true, ok, err end),
	"the source branch advances after review")
wait()
t.expect(pushed, pushError or "the source branch accepts the later commit")
local staleClone, staleCloneError
done = false
catalog:clone(staleReview, "StaleImport", function(value, err)
	done, staleClone, staleCloneError = true, value, err
end)
wait()
t.expect(not staleClone and type(staleCloneError) == "string" and staleCloneError:find("changed", 1, true), "clone approval rejects a branch that moved after review")
t.expect(not os.rename(root .. "/StaleImport", root .. "/StaleImport"), "a stale clone leaves no project files behind")
local hasStale = false
for _, item in ipairs(catalog:list()) do if item.id == "StaleImport" then hasStale = true end end
t.expect(not hasStale, "a stale clone is never registered in the project catalog")

synced.versions:close(); mergedWorkspace.versions:close(); receiverVersions:close(); bare:close()
if not t.summary() then error("Studio Git end-to-end assertions failed") end
end

local ok, err = xpcall(run, debug.traceback)
cleanup()
if not ok then error(err) end
