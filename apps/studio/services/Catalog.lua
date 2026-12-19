local Projects = require("apps.studio.services.Projects")
local Workspace = require("apps.studio.services.Workspace")
local Versions = require("apps.studio.services.Versions")
local Catalog = {}
Catalog.__index = Catalog

local function validCloneRemote(url)
	if type(url) ~= "string" or #url > 2048 or url:find("[%c%s]") then return false end
	local owner, name = url:match("^https://github%.com/([%w%-]+)/([%w_.%-]+)%.git$")
	if not owner then owner, name = url:match("^https://github%.com/([%w%-]+)/([%w_.%-]+)$") end
	if owner and name and not name:find("%.%.") and name:sub(-1) ~= "." then return true end
	-- Local file remotes make the actual libgit2 clone and merge tests fully
	-- offline; Studio's user-facing GitHub form only constructs github.com URLs.
	return url:match("^file:///") ~= nil
end

local function reviewName(ns)
	for index = 1, 100 do
		local name = ".studio-clone-review-" .. tostring(os.time()) .. "-" .. tostring(index)
		if not ns._documentExists(name) then return name end
	end
	return nil
end

function Catalog.new(ns, git, readBundled)
	return setmetatable({ns = ns, git = git, readBundled = readBundled}, Catalog)
end

function Catalog:list()
	-- Persist the bundled registry before creation can append to it.
	if not self.ns._documentRead("projects.json") then
		local source = assert(self.readBundled("apps/studio/Documents/projects.json"), "Project catalog is missing")
		local ok, err = self.ns._documentWrite("projects.json", source)
		assert(ok, err or "Could not save project catalog")
	end
	return Projects.list(function(path)
		local localSource = self.ns._documentRead(path)
		if path == "projects.json" then return localSource end
		return localSource or self.readBundled("apps/studio/Documents/" .. path)
	end, self.ns.json_parse, self.ns._jsonEncode, self.ns._documentWrite)
end

function Catalog:open(id)
	return Workspace.open(self.ns, self.readBundled, self.git, id)
end

-- Fetch and validate into a private, unregistered repository. The returned
-- review owns this repository until clone() or cancel(); no remote file is
-- checked out or executed during inspection.
function Catalog:reviewClone(remoteUrl, branch, credentials, done)
	assert(type(done) == "function", "Clone review requires a completion callback")
	if not validCloneRemote(remoteUrl) then done(nil, "Use an HTTPS github.com repository") return function() end end
	if not Versions.validBranchName(branch) then done(nil, "Choose a valid source branch") return function() end end
	if credentials ~= nil and type(credentials) ~= "string" and type(credentials) ~= "table" then
		done(nil, "Invalid GitHub credentials")
		return function() end
	end
	local temporary = reviewName(self.ns)
	if not temporary then done(nil, "Could not reserve a temporary review folder") return function() end end
	local path = self.ns._documentPath(temporary)
	local versions, err = Versions.open(self.git, path)
	if not versions then done(nil, err or "Could not prepare GitHub review") return function() end end
	local stopped, transfer, completed, sourceReview = false, nil, false, nil
	local function closeAndRemove()
		if versions then versions:close(); versions = nil end
		self.ns._documentRemove(temporary)
	end
	local function cancel()
		if stopped then return end
		stopped = true
		if sourceReview then sourceReview.valid = false end
		if transfer then
			if type(transfer.cancel) == "function" then transfer:cancel()
			elseif type(transfer) == "function" then transfer() end
		end
		closeAndRemove()
	end
	local remoteOk
	remoteOk, err = versions.repo:setRemote("origin", remoteUrl, branch)
	if not remoteOk then cancel(); done(nil, err or "Could not configure GitHub source"); return cancel end
	local auth = type(credentials) == "string" and { username = "x-access-token", token = credentials }
		or credentials or {}
	transfer, err = versions.repo:fetch("origin", branch, auth, function(ok, fetchError)
		if stopped then return end
		transfer = nil
		if not ok then
			stopped = true
			closeAndRemove()
			done(nil, fetchError or "Could not fetch the selected branch")
			return
		end
		local review, reviewError = versions:remoteReview(branch)
		if not review or not review.valid then
			stopped = true
			closeAndRemove()
			done(nil, review and review.error or reviewError or "The selected branch is not a compatible Luapp project")
			return
		end
		local items
		items, reviewError = versions.repo:treeFiles(review.remoteId)
		if not items then
			stopped = true
			closeAndRemove()
			done(nil, reviewError or "Could not inspect the selected branch")
			return
		end
		local files = {}
		for _, item in ipairs(items) do
			local content
			content, reviewError = versions.repo:show(review.remoteId, item.path)
			if not content then
				stopped = true
				closeAndRemove()
				done(nil, reviewError or ("Could not inspect " .. item.path))
				return
			end
			table.insert(files, { path = item.path, status = "A", content = content,
				newContent = content, mode = item.mode,
				binary = content:find("\0", 1, true) ~= nil or item.path:lower():match("%.png$") ~= nil })
		end
		table.sort(files, function(a, b) return a.path < b.path end)
		sourceReview = {
			branch = branch, remoteUrl = remoteUrl, remoteId = review.remoteId,
			relation = review.relation, summary = review.summary, shortId = review.shortId,
			metadata = review.metadata, files = files, _credential = function() return credentials end, valid = true,
			_projectFolder = temporary, _versions = versions,
		}
		sourceReview.cancel = cancel
		completed = true
		done(sourceReview)
	end)
	if not transfer and not completed and not stopped then
		cancel()
		done(nil, err or "Could not start GitHub fetch")
	end
	return cancel
end

-- Approval is explicit: refetch and pin-check the reviewed commit, then check
-- it out in a fresh project repository. Only a complete, reopened workspace is
-- added to the catalog; every failure removes the unregistered project tree.
function Catalog:clone(review, localName, done)
	assert(type(done) == "function", "Clone requires a completion callback")
	local function reject(message)
		if type(review) == "table" and type(review.cancel) == "function" then review.cancel() end
		done(nil, message)
		return function() end
	end
	if type(review) ~= "table" or review.valid ~= true or type(review._versions) ~= "table"
		or type(review.remoteUrl) ~= "string" or not validCloneRemote(review.remoteUrl)
		or not Versions.validBranchName(review.branch) or type(review.remoteId) ~= "string" then
		return reject("Review a compatible source branch before cloning")
	end
	if type(localName) ~= "string" then return reject("Choose a project name") end
	local title = localName:match("^%s*(.-)%s*$")
	local id = title:gsub("[^%w_%-]", "")
	if title == "" or #title > 80 or id == "" or #id > 80 then return reject("Choose a project name between 1 and 80 characters") end
	for _, project in ipairs(self:list()) do
		if project.id == id then return reject("A project with that name already exists") end
	end
	if self.ns._documentExists(id) or self.ns._documentExists(id .. "/project.lua") then
		return reject("A project with that name already exists")
	end
	local previousReviewCancel = review.cancel
	local stopped, transfer, versions = false, nil, nil
	local function cleanup(removeProject)
		if versions then versions:close(); versions = nil end
		if removeProject then self.ns._documentRemove(id) end
		if previousReviewCancel then previousReviewCancel() end
	end
	local function cancel()
		if stopped then return end
		stopped = true
		if transfer then
			if type(transfer.cancel) == "function" then transfer:cancel()
			elseif type(transfer) == "function" then transfer() end
		end
		cleanup(true)
	end
	local root = self.ns._documentPath(id)
	local initialBranch = "studio-import-" .. tostring(os.time()):gsub("[^%w]", "")
	if initialBranch == review.branch then initialBranch = initialBranch .. "-source" end
	local repo, err = self.git.init(root, { initialBranch = initialBranch })
	if not repo then return reject(err or "Could not create the local project") end
	versions, err = Versions.open(self.git, root)
	if not versions then
		repo:close()
		self.ns._documentRemove(id)
		return reject(err or "Could not open the local project")
	end
	repo:close()
	local ok
	ok, err = versions.repo:setRemote("origin", review.remoteUrl, review.branch)
	if not ok then cleanup(true); done(nil, err or "Could not configure the project remote"); return cancel end
	local savedCredentials = type(review._credential) == "function" and review._credential() or nil
	local auth = type(savedCredentials) == "string" and { username = "x-access-token", token = savedCredentials }
		or (type(savedCredentials) == "table" and savedCredentials) or {}
	transfer, err = versions.repo:fetch("origin", review.branch, auth, function(fetched, fetchError)
		if stopped then return end
		transfer = nil
		if not fetched then
			stopped = true
			cleanup(true)
			done(nil, fetchError or "Could not fetch the reviewed project")
			return
		end
		local latest, detail = versions:remoteReview(review.branch)
		if not latest or not latest.valid or latest.remoteId ~= review.remoteId then
			stopped = true
			cleanup(true)
			done(nil, latest and "The source branch changed; review its latest version first"
				or detail or "The source branch is no longer available")
			return
		end
		local checkedOut
		checkedOut, detail = versions.repo:createAndCheckoutBranch(review.branch, latest.remoteRef)
		if not checkedOut then
			stopped = true
			cleanup(true)
			done(nil, detail or "Could not check out the reviewed source")
			return
		end
		local valid, validationError = versions:validateLocalTree("HEAD")
		if valid then valid, validationError = versions:validateHistory() end
		if not valid then
			stopped = true
			cleanup(true)
			done(nil, validationError or "The source branch failed validation")
			return
		end
		local workspaceOk, workspace = pcall(Workspace.open, self.ns, self.readBundled, self.git, id)
		if not workspaceOk then
			stopped = true
			cleanup(true)
			done(nil, tostring(workspace))
			return
		end
		local names = {}
		for _, project in ipairs(self:list()) do table.insert(names, project.id) end
		for _, name in ipairs(names) do
			if name == id then
				stopped = true
				workspace.versions:close()
				cleanup(true)
				done(nil, "A project with that name already exists")
				return
			end
		end
		table.insert(names, id)
		local registered, registerError = self.ns._documentWrite("projects.json", self.ns._jsonEncode(names))
		if not registered then
			stopped = true
			workspace.versions:close()
			cleanup(true)
			done(nil, registerError or "Could not register the cloned project")
			return
		end
		stopped = true
		cleanup(false)
		versions = nil
		done({ id = id, workspace = workspace, remoteId = latest.remoteId, branch = review.branch })
	end)
	if not transfer and not stopped then
		stopped = true
		cleanup(true)
		done(nil, err or "Could not start project fetch")
	end
	return cancel
end

function Catalog:delete(id)
	local names, found = {}, false
	for _, project in ipairs(self:list()) do
		if project.id == id then found = true else table.insert(names, project.id) end
	end
	if not found then return nil, "Choose a project from the project menu" end
	local previous = self.ns._documentRead("projects.json")
	local ok, err = self.ns._documentWrite("projects.json", self.ns._jsonEncode(names))
	if not ok then return nil, err end
	ok, err = self.ns._documentRemove(id)
	if not ok then
		local restored, detail = self.ns._documentWrite("projects.json", previous)
		return nil, tostring(err or "Could not delete project") .. (not restored and ("; restore failed: " .. tostring(detail)) or "")
	end
	return true
end

-- The bundled templates (Documents/templates.lua): {id, title, path}.
function Catalog:templates()
	local source = assert(self.readBundled("apps/studio/Documents/templates.lua"), "Template list is missing")
	return assert(load(source, "@templates.lua", "t", {}))()
end

function Catalog:template(id)
	for _, entry in ipairs(self:templates()) do if entry.id == id then return entry end end
end

function Catalog:create(title, template, idPrefix)
	local reserved = {}
	for _, project in ipairs(self:list()) do reserved[project.id] = true end
	if type(title) ~= "string" then return nil, "Enter a project name" end
	title = title:match("^%s*(.-)%s*$")
	if title == "" or #title > 80 then return nil, "Use a project name between 1 and 80 characters" end
	local entry = self:template(template)
	if not entry then return nil, "Choose a bundled template" end
	local base = title:gsub("[^%w_%-]", "")
	if base == "" then base = "Project" end
	local id, suffix = (idPrefix or "") .. base, 1
	while reserved[id] or self.ns._documentExists(id .. "/project.lua") do
		suffix = suffix + 1
		id = (idPrefix or "") .. base .. suffix
	end
	if suffix > 1 then title = title .. " " .. suffix end
	local root = "apps/studio/Documents/" .. entry.path .. "/"
	local source = assert(self.readBundled(root .. "project.lua"), "Template metadata is missing")
	local metadata = assert(load(source, "@project.lua", "t", {}))()
	local files = {}
	for _, path in ipairs(metadata.files) do files[path] = assert(self.readBundled(root .. path), "Template source is missing") end
	metadata.name, metadata.bundleId = title, "org.luaobjc." .. id:lower()
	local ok, workspace = pcall(Workspace.create, self.ns, self.git, id, metadata, files)
	if not ok then return nil, tostring(workspace) end
	return { id = id, workspace = workspace }
end

-- Prompt creation starts from the bundled native starter, then leaves the
-- prompt in Studio's composer for review. The catalog never contacts a model.
function Catalog:createFromPrompt(title, prompt)
	if type(prompt) ~= "string" or not prompt:match("%S") then
		return nil, "Describe the app you want to make"
	end
	if #prompt > 16000 then return nil, "Keep the app description under 16,000 characters" end
	if type(title) ~= "string" or not title:match("%S") then title = "New App" end
	return self:create(title, "StarterApp", "Prompt")
end
return Catalog
