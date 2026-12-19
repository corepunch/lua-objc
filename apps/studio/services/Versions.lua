-- Project source history and reviewed Git operations. Git itself owns the
-- repository; this service keeps Studio's private files outside its surface.
local Versions = {}
Versions.__index = Versions

local AUTHOR = { name = "Luapp", email = "studio@lua-objc.local" }
local ICONS = { ["AppIcon.png"] = true, ["ProjectIcons/rocket.png"] = true,
	["ProjectIcons/rocket-sketch.png"] = true, ["ProjectIcons/desk.png"] = true }
local ASSET_EXTENSIONS = { txt = true, md = true, png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true }
local MAX_FILE, MAX_TOTAL, MAX_ICON = 128 * 1024, 1024 * 1024, 3 * 1024 * 1024

local function sourcePath(path)
	if type(path) ~= "string" or path == "project.lua" or path:sub(1, 1) == "/" or path:find("\\", 1, true) or path:find("//", 1, true) then return false end
	for part in path:gmatch("[^/]+") do
		local name = part:lower()
		if part == "." or part == ".." or name == ".git" or name == ".lua-objc" or name == "data"
			or name == "settings.json" or name == "credentials.json" or name == "secrets.json" then return false end
	end
	return path:match("^[%w_%-][%w_%-/]*%.lua$") ~= nil
		or path:match("^[%w_%-][%w_%-/]*%.etlua$") ~= nil or path == "AGENTS.md"
end

local function assetPath(path)
	if type(path) ~= "string" or path:sub(1, 1) == "/" or path:find("\\", 1, true) or path:find("//", 1, true) then return false end
	local extension = path:match("%.([%w]+)$")
	if not extension or not ASSET_EXTENSIONS[extension:lower()] then return false end
	for part in path:gmatch("[^/]+") do
		local name = part:lower()
		if part == "." or part == ".." or name == ".git" or name == ".lua-objc" or name == "data"
			or name == "settings.json" or name == "credentials.json" or name == "secrets.json" then return false end
	end
	return path:match("^[%w_%-][%w_%-/]*%.[%w]+$") ~= nil
end

local function projectPath(path)
	return sourcePath(path) or path == "project.lua" or path == ".gitignore" or ICONS[path] or assetPath(path)
end

local function syncPath(path)
	return sourcePath(path) or path == "project.lua" or path == ".gitignore" or ICONS[path]
end

local function branchName(name)
	return type(name) == "string" and #name > 0 and #name <= 80
		and name:match("^[%w][%w._/-]*$") ~= nil and not name:find("..", 1, true)
		and name:sub(-1) ~= "/" and not name:find("//", 1, true)
end

local function clean(repo)
	local status, err = repo:status()
	if not status then return nil, err end
	if #status > 0 then return nil, "Commit or discard project changes before this Git operation" end
	return true
end

-- project.lua is generated as a small literal record. Parse that data grammar
-- directly so a remote manifest can never run as Lua during review.
local function dataManifest(source)
	local position = 1
	local function skip()
		local _, finish = source:find("^%s*", position)
		position = (finish or position - 1) + 1
	end
	local function word(expected)
		skip()
		local finish = position + #expected - 1
		if source:sub(position, finish) ~= expected then return false end
		position = finish + 1
		return true
	end
	local function quoted()
		skip()
		if source:sub(position, position) ~= '"' then return nil end
		position = position + 1
		local chars = {}
		while position <= #source do
			local char = source:sub(position, position)
			position = position + 1
			if char == '"' then return table.concat(chars) end
			if char == "\\" then
				local escape = source:sub(position, position)
				position = position + 1
				local simple = { ["\\"] = "\\", ['"'] = '"', n = "\n", r = "\r", t = "\t", b = "\b", f = "\f", v = "\v" }
				if simple[escape] then table.insert(chars, simple[escape])
				elseif escape == "x" then
					local hex = source:sub(position, position + 1)
					if not hex:match("^%x%x$") then return nil end
					table.insert(chars, string.char(tonumber(hex, 16))); position = position + 2
				elseif escape:match("%d") then
					local digits = escape .. source:sub(position, position + 1):match("^%d?%d?")
					position = position + #digits - 1
					local byte = tonumber(digits)
					if not byte or byte > 255 then return nil end
					table.insert(chars, string.char(byte))
				elseif escape == "\n" then table.insert(chars, "\n")
				else return nil end
			else table.insert(chars, char) end
		end
		return nil
	end
	local function identifier()
		skip()
		local value = source:match("^([%a_][%w_]*)", position)
		if value then position = position + #value end
		return value
	end
	if not word("return") or not word("{") then return nil end
	local result, seen = {}, {}
	while true do
		skip()
		if word("}") then break end
		local key = identifier()
		if not key or seen[key] or not word("=") then return nil end
		seen[key] = true
		if key == "files" then
			if not word("{") then return nil end
			local files = {}
			while true do
				skip()
				if word("}") then break end
				local file = quoted()
				if not file then return nil end
				table.insert(files, file)
				word(",")
			end
			result.files = files
		else
			if key ~= "name" and key ~= "bundleId" and key ~= "appIcon" and key ~= "projectIcon" then return nil end
			result[key] = quoted()
			if result[key] == nil then return nil end
		end
		word(",")
	end
	skip()
	if position <= #source then return nil end
	return result
end

local function manifest(repo, revision, tree, readOverride)
	local function read(path)
		if readOverride then return readOverride(path) end
		return repo:show(revision, path)
	end
	local text, err = read("project.lua")
	if not text or #text > 16 * 1024 then return nil, err or "Remote project manifest is missing or too large" end
	local value = dataManifest(text)
	if type(value) ~= "table" then return nil, "Invalid remote project manifest data" end
	if type(value.name) ~= "string" or #value.name > 80
		or type(value.bundleId) ~= "string" or not value.bundleId:match("^[%w_%-%.]+$")
		or not value.bundleId:find(".", 1, true)
		or type(value.appIcon) ~= "string" or #value.appIcon > 100
		or type(value.projectIcon) ~= "string" or not ({ desk = true, rocket = true, ["rocket-sketch"] = true })[value.projectIcon]
		or type(value.files) ~= "table" then return nil, "Remote project manifest has invalid metadata" end
	local expected, total = { ["project.lua"] = true }, 0
	for _, path in ipairs(value.files) do
		if not sourcePath(path) or expected[path] then return nil, "Remote project manifest has an invalid or duplicate source path" end
		expected[path] = true
	end
	for path in pairs(ICONS) do
		if path == "AppIcon.png" or tree[path] then expected[path] = true end
	end
	if not tree[".gitignore"] then return nil, "Remote project is missing Studio's private-data rules" end
	expected[".gitignore"] = true
	for path in pairs(tree) do
		if not syncPath(path) then return nil, "Remote repository contains a path Studio will not import: " .. path end
		if not expected[path] then
			return nil, "Remote repository contains a path Studio will not import: " .. path
		end
		if tree[path].mode ~= nil and tree[path].mode ~= 33188 then return nil, "Remote project contains a non-regular file: " .. path end
	end
	local ignore, ignoreError = read(".gitignore")
	if not ignore then return nil, ignoreError or "Remote private-data rules are missing" end
	if #ignore > 16 * 1024 then return nil, "Remote .gitignore is too large" end
	local rules = {}
	for rule in ignore:gmatch("[^\r\n]+") do
		if rule:sub(1, 1) == "!" then return nil, "Remote .gitignore may not override Studio's private-data rules" end
		rules[rule] = true
	end
	for _, requiredRule in ipairs({ "/data/", "/settings.json", "/.lua-objc/" }) do
		if not rules[requiredRule] then return nil, "Remote .gitignore does not protect " .. requiredRule end
	end
	for path in pairs(expected) do
		if not tree[path] then return nil, "Remote manifest references a missing file: " .. path end
		if sourcePath(path) or ICONS[path] then
			local content, readError = read(path)
			if not content then return nil, readError or ("Could not read " .. path) end
			if ICONS[path] then
				if #content > MAX_ICON then return nil, "Remote icon is too large: " .. path end
			else
				if #content > MAX_FILE then return nil, "Remote source file is too large: " .. path end
				total = total + #content
				if total > MAX_TOTAL then return nil, "Remote project exceeds the source size limit" end
			end
			if path:match("%.lua$") then
				local compiled, compileError = load(content, "@" .. path, "t", {})
				if not compiled then return nil, "Invalid Lua source in " .. path .. ": " .. tostring(compileError) end
			elseif path:match("%.etlua$") then
				local parser = require("etlua").Parser()
				local code, compileError = parser:compile_to_lua(content)
				if not code then return nil, "Invalid template in " .. path .. ": " .. tostring(compileError) end
			end
		end
	end
	local required = { "init.lua", "Model.lua", "Controller.lua" }
	for _, path in ipairs(required) do if not expected[path] then return nil, "Remote project is missing " .. path end end
	local hasView = false
	for path in pairs(expected) do if path:match("%.etlua$") then hasView = true end end
	if not hasView then return nil, "Remote project needs an etlua view" end
	return value
end

function Versions.open(git, root)
	local repo, err = git.open(root)
	if not repo then repo, err = git.init(root) end
	if not repo then return nil, err end
	return setmetatable({ repo = repo, root = root }, Versions)
end

function Versions:record(message, author)
	local files, err
	if type(self.repo.files) == "function" then
		files, err = self.repo:files()
		if not files then return nil, err end
	else
		local ok
		ok, err = self.repo:add()
		if not ok then return nil, err end
		local status
		status, err = self.repo:status()
		if not status then return nil, err end
		for _, entry in ipairs(status) do if entry.index then return self.repo:commit(message, author or AUTHOR) end end
		return false
	end
	local allowed = {}
	for _, path in ipairs(files) do
		if projectPath(path) then table.insert(allowed, path) end
	end
	local status
	status, err = self.repo:status()
	if not status then return nil, err end
	for _, item in ipairs(status) do
		if not projectPath(item.path) then
			return nil, "Refusing to stage a private or unsupported project path: " .. tostring(item.path)
		end
		if item.path == ".gitignore" and item.worktree ~= "untracked" then
			return nil, "Studio's private-data .gitignore is protected from later edits"
		end
		if item.worktree == "untracked" then table.insert(allowed, item.path) end
	end
	local ok
	ok, err = self.repo:add(allowed)
	if not ok then return nil, err end
	status, err = self.repo:status()
	if not status then return nil, err end
	for _, entry in ipairs(status) do
		if entry.index then return self.repo:commit(message, author or AUTHOR) end
	end
	return false
end

function Versions:checkpoint(message, author)
	return self:record(message or "Checkpoint source", author)
end

function Versions:validateLocalTree(revision)
	if type(self.repo.treeFiles) ~= "function" then return true end
	local items, err = self.repo:treeFiles(revision or "HEAD")
	if not items then return nil, err end
	local tree = {}
	for _, item in ipairs(items) do tree[item.path] = item end
	local value, validationError = manifest(self.repo, revision or "HEAD", tree)
	if not value then return nil, validationError end
	return true
end

function Versions:validateHistory()
	if type(self.repo.treeFiles) ~= "function" then return true end
	local commits, err = self.repo:log({ from = "HEAD" })
	if not commits then return nil, err end
	for _, commit in ipairs(commits) do
		local files
		files, err = self.repo:treeFiles(commit.id)
		if not files then return nil, err end
		for _, item in ipairs(files) do
			if not syncPath(item.path) then
				return nil, "Project history contains a private or unsupported path: " .. item.path
			end
			if item.mode ~= 33188 then return nil, "Project history contains a non-regular file: " .. item.path end
		end
	end
	return true
end

function Versions:log(limit)
	return self.repo:log({ limit = limit })
end

function Versions:inspect(id)
	if type(id) ~= "string" or not id:match("^[%da-fA-F]+$") or #id < 7 or #id > 40 then return nil, "Invalid version" end
	local log, err = self.repo:log({ limit = 1, from = id })
	if not log then return nil, err end
	local entry = log[1]
	if not entry or entry.id:sub(1, #id) ~= id then return nil, "Version not found" end
	local previous = self.repo:log({ limit = 1, from = entry.id })
	local parent = entry.parent or (previous and previous[2] and previous[2].id)
	local changes = parent and self.repo:diffBetween(parent, entry.id) or self.repo:diffBetween("", entry.id)
	if not changes then changes = {} end
	for _, file in ipairs(changes) do
		if sourcePath(file.path) or file.path == ".gitignore" then
			file.oldContent = file.status == "A" and "" or self.repo:show(parent or entry.id, file.oldPath or file.path) or ""
			file.newContent = file.status == "D" and "" or self.repo:show(entry.id, file.path) or ""
		end
	end
	return { id = entry.id, shortId = entry.shortId, summary = entry.summary, author = entry.author,
		time = entry.time, files = changes }
end

function Versions:branches()
	if type(self.repo.branches) ~= "function" then return {} end
	return self.repo:branches()
end

function Versions:createBranch(name, from)
	if not branchName(name) then return nil, "Enter a valid branch name" end
	local ok, err = clean(self.repo)
	if not ok then return nil, err end
	return self.repo:createBranch(name, from)
end

function Versions:switchBranch(name)
	if not branchName(name) then return nil, "Choose a valid branch" end
	local ok, err = clean(self.repo)
	if not ok then return nil, err end
	return self.repo:checkout(name)
end

function Versions:preserveRemoteBranch(branch, name, expectedId)
	if type(branch) == "table" then expectedId, branch = branch.remoteId, branch.branch end
	if not branchName(branch) or not branchName(name) then return nil, "Enter a valid branch name" end
	local remoteRef = "refs/remotes/origin/" .. branch
	local ok, err = clean(self.repo)
	if not ok then return nil, err end
	if expectedId then
		local current = self.repo:log({ limit = 1, from = remoteRef })
		if not current or not current[1] or current[1].id ~= expectedId then
			return nil, "The remote branch changed; review its latest version first"
		end
	end
	if type(self.repo.createAndCheckoutBranch) == "function" then
		return self.repo:createAndCheckoutBranch(name, remoteRef)
	end
	local created
	created, err = self.repo:createBranch(name, remoteRef)
	if not created then return nil, err end
	return self.repo:checkout(name)
end

function Versions:remoteReview(branch)
	if not branchName(branch) then return nil, "Choose a valid remote branch" end
	local remoteRef = "refs/remotes/origin/" .. branch
	local commits, err = self.repo:log({ limit = 1, from = remoteRef })
	if not commits then return nil, err end
	local tip = commits[1]
	if not tip then return nil, "Fetch this branch before reviewing it" end
	local treeItems
	treeItems, err = self.repo:treeFiles(tip.id)
	if not treeItems then return nil, err end
	local tree = {}
	for _, item in ipairs(treeItems) do tree[item.path] = item end
	local valid, validationError = manifest(self.repo, tip.id, tree)
	local localBranch = self.repo:branches()
	local current
	for _, item in ipairs(localBranch or {}) do if item.current then current = item.name; break end end
	local relation, ahead, behind
	if valid then
		local comparison
		comparison, err = self.repo:compare("HEAD", tip.id)
		if comparison then relation, ahead, behind = comparison.relation, comparison.ahead, comparison.behind end
	end
	local changed = {}
	if valid and relation then
		changed = self.repo:diffBetween("HEAD", tip.id) or {}
		for _, file in ipairs(changed) do
			if sourcePath(file.path) or file.path == ".gitignore" then
				file.oldContent = file.status == "A" and "" or self.repo:show("HEAD", file.oldPath or file.path) or ""
				file.newContent = file.status == "D" and "" or self.repo:show(tip.id, file.path) or ""
			end
		end
	end
	return { branch = branch, remoteRef = remoteRef, remoteId = tip.id, currentBranch = current,
		relation = relation or "unavailable", ahead = ahead or 0, behind = behind or 0,
		files = changed, valid = valid ~= nil, error = validationError,
		metadata = valid, summary = tip.summary, shortId = tip.shortId }
end

-- Build a read-only three-way review. The native Git layer computes the merge
-- base and clean file merges without touching the worktree; Studio validates
-- both histories and the complete prospective tree before exposing approval.
function Versions:mergeReview(branch)
	if not branchName(branch) then return nil, "Choose a valid remote branch" end
	if type(self.repo.mergePreview) ~= "function" then return nil, "Three-way merge is unavailable" end
	local ok, err = clean(self.repo)
	if not ok then return nil, err end
	local remote = self:remoteReview(branch)
	if not remote or not remote.valid then return nil, remote and remote.error or "Fetch this branch before reviewing it" end
	if remote.relation ~= "diverged" then return nil, "Choose a remote branch with divergent changes" end
	local head, headError = self.repo:head()
	if not head or not head.id or head.unborn or head.detached then return nil, headError or "Check out a committed local branch first" end
	local localValid, localError = self:validateLocalTree(head.id)
	if not localValid then return nil, localError end
	local historyValid, historyError = self:validateHistory()
	if not historyValid then return nil, historyError end
	local preview
	preview, err = self.repo:mergePreview(head.id, remote.remoteId)
	if not preview then return nil, err or "Could not inspect the merge" end
	local conflicts, mergeFiles = {}, {}
	for _, item in ipairs(preview.conflicts or {}) do
		if not syncPath(item.path) then return nil, "Merge contains a private or unsupported path: " .. tostring(item.path) end
		conflicts[item.path] = item
	end
	for _, item in ipairs(preview.files or {}) do
		if not syncPath(item.path) then return nil, "Merge contains a private or unsupported path: " .. tostring(item.path) end
		if item.binary then item.manualAllowed = false end
		table.insert(mergeFiles, item)
	end
	for _, item in ipairs(preview.conflicts or {}) do
		item.status = item.status or "M"
		item.conflict = true
		item.binary = item.baseBinary or item.oursBinary or item.theirsBinary or false
		table.insert(mergeFiles, item)
	end
	table.sort(mergeFiles, function(a, b) return a.path < b.path end)
	return { branch = branch, remoteRef = remote.remoteRef, baseId = preview.base,
		oursOid = preview.ours or head.id, theirsOid = preview.theirs or remote.remoteId,
		oursId = preview.ours or head.id, theirsId = preview.theirs or remote.remoteId,
		currentBranch = head.branch, remoteId = remote.remoteId,
		files = mergeFiles, automaticFiles = preview.files or {},
		conflicts = preview.conflicts or {}, valid = true }
end

local function resolutionContent(resolution, ours, theirs)
	if resolution == "ours" then return ours end
	if resolution == "theirs" then return theirs end
	if resolution == "delete" then return nil end
	if type(resolution) == "string" then return resolution end
	if type(resolution) == "table" and type(resolution.content) == "string" then return resolution.content end
	return nil, "Resolve every overlapping file before applying the merge"
end

-- Commit only the exact merge shown in the review. Native commitMerge repeats
-- the clean-worktree and pinned-HEAD checks immediately before creating a
-- commit with both parents; this service adds project-specific validation.
function Versions:applyMerge(review, resolutions)
	if type(review) ~= "table" or not branchName(review.branch) or type(resolutions) ~= "table" then
		return nil, "Review the merge before applying it"
	end
	local current, err = self:mergeReview(review.branch)
	if not current then return nil, err end
	if current.oursOid ~= review.oursOid or current.theirsOid ~= review.theirsOid
		or current.baseId ~= review.baseId then return nil, "The branches changed; review the merge again" end
	local treeItems
	treeItems, err = self.repo:treeFiles(current.oursOid)
	if not treeItems then return nil, err end
	local tree, contents = {}, {}
	for _, item in ipairs(treeItems) do tree[item.path] = { path = item.path, mode = item.mode } end
	local function read(path)
		if contents[path] ~= nil then return contents[path] end
		local value, readError = self.repo:show(current.oursOid, path)
		if value then contents[path] = value end
		return value, readError
	end
	for _, item in ipairs(current.automaticFiles or current.files) do
		if item.status == "D" then
			tree[item.path], contents[item.path] = nil, nil
		else
			if type(item.content) ~= "string" then return nil, "Git could not inspect the merged file: " .. item.path end
			tree[item.path] = { path = item.path, mode = item.mode or 33188 }
			contents[item.path] = item.content
		end
	end
	local nativeResolutions = {}
	for _, item in ipairs(current.conflicts) do
		local choice = resolutions[item.path]
		if (item.baseBinary or item.oursBinary or item.theirsBinary)
			and choice ~= "ours" and choice ~= "theirs" and choice ~= "delete" then
			return nil, "Choose the local or remote version for binary file " .. item.path
		end
		local value, resolveError = resolutionContent(resolutions[item.path], item.ours, item.theirs)
		if resolveError then return nil, resolveError .. ": " .. item.path end
		if value == nil then
			-- A deletion is valid only when explicitly selected. Missing choices
			-- are rejected above, before reaching this point.
			if resolutions[item.path] ~= "delete" and item.ours ~= nil and item.theirs ~= nil then
				return nil, "Choose how to resolve " .. item.path
			end
			tree[item.path], contents[item.path] = nil, nil
			nativeResolutions[item.path] = "delete"
		else
			if not sourcePath(item.path) and not (assetPath(item.path) or item.path == ".gitignore" or ICONS[item.path] or item.path == "project.lua") then
				return nil, "Merge contains a private or unsupported path: " .. item.path
			end
			tree[item.path] = { path = item.path, mode = 33188 }
			contents[item.path] = value
			nativeResolutions[item.path] = { content = value }
		end
	end
	for path in pairs(resolutions) do
		if not current.conflicts or not (function()
			for _, item in ipairs(current.conflicts) do if item.path == path then return true end end
			return false
		end)() then return nil, "Merge resolution does not match a reviewed conflict: " .. tostring(path) end
	end
	local valid, validationError = manifest(self.repo, current.oursOid, tree, read)
	if not valid then return nil, validationError end
	local model = require("apps.studio.Model")
	local projectFiles = {}
	for path, item in pairs(tree) do
		if sourcePath(path) then
			local content, readError = read(path)
			if not content then return nil, readError or ("Could not inspect merged source: " .. path) end
			projectFiles["demo/playground/" .. path] = content
		end
	end
	valid, validationError = model.validate(projectFiles)
	if not valid then return nil, validationError end
	local safe, safetyError = clean(self.repo)
	if not safe then return nil, safetyError end
	if type(self.repo.commitMerge) ~= "function" then return nil, "Three-way merge commits are unavailable" end
	return self.repo:commitMerge(current.oursOid, current.theirsOid, "Merge " .. current.branch, nativeResolutions, AUTHOR)
end

function Versions:applyRemoteReview(review)
	if type(review) ~= "table" or not branchName(review.branch) then return nil, "Review the remote branch before applying it" end
	local current, err = self:remoteReview(review.branch)
	if not current then return nil, err end
	if not current.valid then return nil, current.error or "Remote project failed validation" end
	if current.remoteId ~= review.remoteId then return nil, "The remote branch changed; review its latest version first" end
	if current.relation == "equal" then return false, "Branches are already in sync" end
	if current.relation ~= "remote" then return nil, "This remote branch is not a fast-forward of the current branch" end
	local ok
	ok, err = clean(self.repo)
	if not ok then return nil, err end
	return self.repo:fastForward(current.remoteId)
end

function Versions:restoreSource(id, storage, files, modelId)
	if type(id) ~= "string" or #id ~= 40 or not id:match("^[%da-fA-F]+$") then return nil, "Choose a version from this project's history" end
	local checkpoint, checkpointError = self:record("Before version restore")
	if checkpoint == nil then return nil, checkpointError end
	local items, err = self.repo:treeFiles(id)
	if not items then return nil, err end
	local tree = {}
	for _, item in ipairs(items) do tree[item.path] = item end
	local valid, validationError = manifest(self.repo, id, tree)
	if not valid then return nil, validationError end
	local restored = {}
	for path in pairs(tree) do
		if sourcePath(path) then
			local content, readError = self.repo:show(id, path)
			if not content then return nil, readError end
			restored["demo/playground/" .. path] = content
		end
	end
	local Workspace = require("apps.studio.Model")
	local ok
	ok, err = Workspace.validate(restored)
	if not ok then return nil, err end
	local old = {}
	for path, content in pairs(files) do old[path] = content end
	ok, err = storage.save({ files = restored, modelId = modelId })
	if not ok then return nil, err end
	local commit, commitError = self:record("Restore " .. id:sub(1, 7))
	if not commit then
		local rollback, rollbackError = storage.save({ files = old, modelId = modelId })
		return nil, tostring(commitError or "Could not record restored source") .. (not rollback and ("; saved source rollback failed: " .. tostring(rollbackError)) or "")
	end
	return commit, restored
end

function Versions:close()
	self.repo:close()
end

Versions.validBranchName = branchName
Versions.clean = clean
return Versions
