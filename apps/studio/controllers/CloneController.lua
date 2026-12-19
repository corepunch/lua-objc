local DataModel = require("data.model")

local Clone = {}
Clone.__index = Clone

local function value(text, fallback)
	if type(text) ~= "string" then return fallback or "" end
	return text:match("^%s*(.-)%s*$")
end

function Clone.new(root)
	return setmetatable({root = root, busy = false, generation = 0}, Clone)
end

function Clone:data()
	local file = self.selectedFile
	local source = file and not file.binary and (file.content or file.newContent or "") or ""
	local files = {}
	for _, item in ipairs(self.review and self.review.files or {}) do
		item.id = item.path
		item.detail = item.status or (item.content and "Source available" or "File")
		table.insert(files, item)
	end
	return {
		title = "Clone from GitHub",
		owner = self.owner or "",
		repository = self.repository or "",
		branch = self.branch or "main",
		projectName = self.projectName or "",
		message = self.message or "",
		busy = self.busy == true,
		review = self.review,
		reviewFiles = files,
		selectedFile = file,
		source = source,
		binary = file and file.binary == true,
		deviceCode = self.root.github and self.root.github.deviceCode,
		githubLogin = require("apps.studio.models.GitHub").current().login,
		language = file and file.path:match("%.etlua$") and "etlua" or "lua",
	}
end

function Clone:refresh(message)
	if message ~= nil then self.message = message end
	local root = self.root
	local account = require("apps.studio.models.GitHub").current()
	if (self.owner == nil or self.owner == "") and account.login and account.login ~= "" then self.owner = account.login end
	if root.sheetKind == "Clone" then
		local data = self:data()
		data.actions = root.actions
		root.sheetData = data
		root.sheets:update(data)
	else
		root.status = self.message or ""
		root:render()
	end
end

function Clone:signIn()
	if self.busy then return end
	if not self.root.github then return self:refresh("GitHub sign-in is unavailable") end
	return self.root.github:browserSignIn()
end

function Clone:show()
	local account = require("apps.studio.models.GitHub").current()
	self:cancelReview()
	self.owner, self.repository, self.branch = account.owner or "", "", "main"
	self.projectName, self.message, self.selectedFile, self.review = "", "", nil, nil
	self.busy = false
	self.root:showSheet("Clone", self:data())
end

function Clone:edit(field, text)
	if self.busy then return end
	self[field] = text
	if field == "owner" or field == "repository" or field == "branch" then
		self:cancelReview()
		self.selectedFile = nil
	end
	self:refresh("")
end

function Clone:cancelReview()
	self.generation = (self.generation or 0) + 1
	local cancel = self.cancel
	local review = self.review
	self.cancel, self.review = nil, nil
	if type(cancel) == "function" then pcall(cancel) end
	if review and type(review.cancel) == "function" then pcall(review.cancel) end
end

function Clone:reviewSource()
	if self.busy then return nil end
	local owner = value(self.owner)
	local repository = value(self.repository)
	local branch = value(self.branch, "main")
	local localName = value(self.projectName)
	if owner == "" or not owner:match("^[%w%-]+$") then return self:refresh("Enter a GitHub owner or organization name") end
	if repository == "" or not repository:match("^[%w_.%-]+$") then return self:refresh("Enter a valid GitHub repository name") end
	if branch == "" then return self:refresh("Enter a branch name") end
	if localName ~= "" and not localName:match("^[%w_%-]+$") then return self:refresh("Use letters, numbers, underscores, or hyphens for the local project name") end
	self:cancelReview()
	local generation = self.generation
	self.busy, self.message = true, "Downloading source for review…"
	self:refresh()
	local url = "https://github.com/" .. owner .. "/" .. repository .. ".git"
	local token
	if self.root.device and self.root.device.github and self.root.device.github.credentials then
		local ok, saved = pcall(self.root.device.github.credentials.read)
		if ok then token = saved end
	end
	local callback = DataModel.bound(self.root.store, function(review, err)
		if self.generation ~= generation then return end
		self.busy, self.cancel = false, nil
		if not review then
			self.review, self.selectedFile = nil, nil
			self:refresh("Could not review GitHub source: " .. tostring(err or "unknown error"))
			return
		end
		self.review = review
		self.selectedFile = review.files and review.files[1] or nil
		self:refresh("Review the downloaded files. No project has been created or run yet.")
	end)
	local ok, cancelOrError, err = pcall(self.root.catalog.reviewClone, self.root.catalog, url, branch, token, callback)
	if not ok then
		self.busy = false
		self:refresh("Could not review GitHub source: " .. tostring(cancelOrError))
		return nil, cancelOrError
	end
	if type(cancelOrError) == "function" then self.cancel = cancelOrError
	elseif not cancelOrError and not self.review then
		self.busy = false
		self:refresh("Could not start GitHub review: " .. tostring(err or "unknown error"))
	end
	return true
end

function Clone:selectFile(_, _, row)
	if not self.review or not row or not row.id then return end
	for _, file in ipairs(self.review.files or {}) do
		if file.path == row.id then self.selectedFile = file; break end
	end
	self:refresh(self.message)
end

function Clone:confirm()
	if self.busy or not self.review then return nil end
	local name = value(self.projectName)
	if name == "" then return self:refresh("Choose a local project name") end
	if not name:match("^[%w_%-]+$") then return self:refresh("Use letters, numbers, underscores, or hyphens for the local project name") end
	local root = self.root
	local repo = value(self.owner) .. "/" .. value(self.repository)
	local branch, review = value(self.branch, "main"), self.review
	return root.ns.confirm({title = "Clone and run “" .. repo .. "”?",
		message = "Create “" .. name .. "” from the reviewed " .. branch .. " branch, preserve its Git history, open it in the local editor, and run the reviewed source in Luapp's local preview. This executes the project on this device. Nothing is published or pushed to GitHub.",
		destructive = "Clone and Run", cancel = "Cancel",
		action = DataModel.bound(root.store, function()
			if self.review ~= review then self:refresh("The reviewed source is no longer available. Review it again."); return nil end
			if root.session then
				local saved, err = root.session:saveDrafts()
				if not saved then self:refresh("Save or undo your current edits first: " .. tostring(err)); return nil, err end
			end
			self.busy = true
			self:refresh("Creating the local project…")
			local generation = self.generation
			local callback = DataModel.bound(root.store, function(project, err)
				if self.generation ~= generation then return end
				self.busy, self.cancel = false, nil
				if not project then self:refresh("Could not clone project: " .. tostring(err or "unknown error")); return end
				if review.cancel then pcall(review.cancel) end
				self.review = nil
				root:closeSheet()
				root.projects = root.catalog:list()
				local ok, openError = root:openProject(project.id)
				if not ok then self.message = "Project cloned, but could not open it: " .. tostring(openError); root.status = self.message; root:render() end
			end)
			local ok, result, err = pcall(root.catalog.clone, root.catalog, review, name, callback)
			if not ok then self.busy = false; self:refresh("Could not clone project: " .. tostring(result)); return nil, result end
			if type(result) == "function" then self.cancel = result
			elseif not result and not self.review then self.busy = false; self:refresh("Could not start clone: " .. tostring(err or "unknown error")) end
		end)})
end

function Clone:cancelOperation()
	if self.busy and type(self.cancel) == "function" then pcall(self.cancel) end
	self.busy = false
	self:cancelReview()
	self:refresh("Cancelled. No project was created.")
end

return Clone
