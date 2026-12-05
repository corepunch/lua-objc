local xml = require("ui.xml")
local Template = require("ui.template")
local DataModel = require("data.model")
local Connection = require("data.appwrite.connection")
local Session = require("apps.studio.services.Session")
local Catalog = require("apps.studio.services.Catalog")
local Device = require("apps.studio.services.Device")
local Export = require("apps.studio.services.Export")
local Preview = require("apps.studio.services.Preview")
local PreviewController = require("apps.studio.controllers.PreviewController")
local ChatController = require("apps.studio.controllers.ChatController")
local RailController = require("apps.studio.controllers.RailController")
local GitHubController = require("apps.studio.controllers.GitHubController")
local SheetController = require("apps.studio.controllers.SheetController")
local PhoneController = require("apps.studio.controllers.PhoneController")
local Theme = require("apps.studio.helpers.Theme")
local Rail = require("apps.studio.helpers.Rail")
local Git = require("apps.studio.helpers.Git")
local ProjectList = require("apps.studio.helpers.ProjectList")
local Projects = require("apps.studio.services.Projects")
local Code = require("apps.studio.helpers.Code")
local Store = require("apps.studio.Store")
local PREFIX = "demo/playground/"
local Controller = {}
Controller.__index = Controller
local function showcase(read)
	local path = os.getenv("LUA_STUDIO_SHOWCASE")
	if not path or path == "" then return nil end
	local data = assert(load(assert(read(path)), "@" .. path, "t", {}))()
	local files = {}
	for _, name in ipairs(data.files) do
		local file = data.project .. "/" .. name
		files[file] = assert(read(file))
	end
	data.sources = files
	data.entry = data.project:gsub("/", ".") .. ".init"
	return data
end

function Controller.new(options)
	options = options or {}
	return setmetatable({ ns = options.ns, store = Store(), catalog = options.catalog,
		device = options.device, sheets = options.sheets, previewFactory = options.previewFactory,
		previewPane = PreviewController.new(), chat = ChatController.new(), rail = RailController.new(),
		panel = "preview", commitDraft = "", mode = "chat" }, Controller)
end

function Controller:renderPreview()
	if self.showcase then return self.preview:render(self.showcase.sources, self.showcase.entry) end
	return self.preview:render(self.model.files)
end

function Controller:saveSource()
	local ok, err = self.session:saveDrafts()
	self.status = ok and "Saved" or tostring(err)
	self:render()
	return ok, err
end

function Controller:reloadPreview()
	if self.session then
		local saved, err = self.session:saveDrafts()
		if not saved then self.status = tostring(err); self:render(); return nil, err end
	end
	local controller, err = self:renderPreview()
	if controller then self.previewContent, self.status = controller, "Ready"
	else self.status = "Preview failed: " .. tostring(err) end
	self:render()
	if controller then return true end
	return nil, err
end

function Controller:selectFile(path)
	if type(path) ~= "string" or not self.model.files[PREFIX .. path] then return end
	self.selectedFile = path
	self:render()
end

-- A commit reports on the Source Control status line, whatever its outcome.
function Controller:commitProject(message)
	local function report(status, ...)
		self.status, self.commitStatus = status, status
		self:render()
		return ...
	end
	if not self.versions then return report("No project repository", nil, "No project repository") end
	if self.session then
		local saved, err = self.session:saveDrafts()
		if not saved then return report(tostring(err), nil, err) end
	end
	local id, err = self.versions:record(message)
	if id == nil then return report("Commit failed: " .. tostring(err), id, err) end
	if id then self.commitDraft = "" end
	return report(id and "Committed " .. id:sub(1, 7) or "No changes to commit", id, err)
end

function Controller:openProject(id)
	if self.github and self.github.busy then self.status = "Finish or cancel the GitHub operation first"; self:render(); return nil, self.status end
	DataModel.bind(self.store)
	local projects, found = self.catalog:list(), false
	for _, project in ipairs(projects) do if project.id == id then found = true end end
	if not found then self.status = "Choose a project in Projects"; self:render(); return nil, self.status end
	if self.session then
		local ok, err = self.session:saveDrafts()
		if not ok then self.status = "Save or undo your edits first: " .. tostring(err); self:render(); return nil, err end
	end
	self.chat:stop()
	local ok, workspace = pcall(self.catalog.open, self.catalog, id)
	if not ok then self.status = tostring(workspace); self:render(); return nil, self.status end
	if self.versions then self.versions:close() end
	self.projects, self.activeProject = projects, nil
	for _, project in ipairs(self.projects) do
		project.selected = project.id == id
		if project.selected then self.activeProject = project end
		if self.ns._documentExists(project.id .. "/AppIcon.png") then
			project.imagePath = self.ns._documentPath(project.id .. "/AppIcon.png")
		end
	end
	self.projectWorkspace, self.versions = workspace, workspace.versions
	self.session = Session.open(workspace.storage, workspace.seed, id)
	self.model = self.session.workspace
	if self.preview then self.preview:close() end
	self.preview = self.previewFactory and self.previewFactory(workspace)
		or Preview.new(self.ns, self.ns._readFile, workspace.localStorage)
	-- Keep track of the mounted content until showPreview replaces or clears it.
	self.previewContent = nil
	self.selectedFile, self.showcase = "Controller.lua", nil
	self.actions = self:workspaceActions()
	self.chat:attach(self.session, self.device, function() return self:reloadPreview() end,
		DataModel.bound(self.store, function() self:render(); self:showLatestTurn() end),
		function(action, value) return self.preview:interact(action, value) end)
	self:reloadPreview()
	return true
end

-- The code pane: the project files and the selected source.
function Controller:codeData()
	local code = Code.presentation(self.model.files, self.selectedFile or "Controller.lua")
	self.selectedFile = code.selected
	if code.selected then code.text = self.model:source(PREFIX .. code.selected) end
	return code
end

-- The side column: the view the rail chose. Only the shown view's data is
-- gathered, so the history is read from Git only while it is on screen.
function Controller:sideData()
	local preview = self.previewPane:presentation()
	local side = { panel = self.panel, width = Rail.columnWidth, preview = preview,
		files = { projectTitle = self.activeProject and self.activeProject.title or "Project" },
		git = Git.presentation({ message = self.commitDraft, status = self.commitStatus, busy = self.chat.agent.busy }),
		projects = ProjectList.presentation(self.projects, self:iconChoices()) }
	local history = self.panel == "git" and self.versions and Git.history(self.versions:log(50), os.time()) or {}
	return side, history, ProjectList.rows(self.projects)
end

function Controller:iconChoices()
	local choices = {}
	local project = self.activeProject
	for _, choice in ipairs(Projects.iconChoices) do
		table.insert(choices, {title = choice.title, symbol = choice.symbol,
			imagePath = project and self.ns._documentPath(project.id .. "/ProjectIcons/" .. choice.file) or "",
			selected = project ~= nil and project.projectIcon == choice.id, action = "selectProjectIcon_" .. choice.id})
	end
	return choices
end

function Controller:selectProjectIcon(choice)
	local ok, err = self.projectWorkspace.selectIcon(choice.id)
	if ok then
		local project = self.activeProject
		project.projectIcon, project.appIcon, project.icon = choice.id, choice.symbol, choice.symbol
		self.status = "Project icon: " .. choice.title
	else self.status = "Icon update failed: " .. tostring(err) end
	self:render()
end

-- The conversation, as the chat pane and the phone sheet present it.
function Controller:chatData(code)
	local chat = self.chat:presentation(self.showcase and self.showcase.conversation, code)
	chat.projectTitle = self.activeProject and self.activeProject.title or "Project"
	return chat
end

function Controller:workspaceData()
	if not self.model then
		return {empty = true, status = self.status or "", projects = self.projects or {}, actions = self.actions}
	end
	local side, history, projectRows = self:sideData()
	local code = self:codeData()
	local chat = self:chatData(code)
	chat.mode = self.mode
	return { rail = self.rail:presentation(self.panel), side = side, chat = chat,
		code = code, codeFiles = code.files, history = history, projectRows = projectRows,
		syntaxRules = Code.rules, actions = self.actions }
end

function Controller:render()
	if self.phone then return self.phone:render() end
	if not self.workspace then return end
	local data = self:workspaceData()
	local hideSky = data.empty == true
	if self.sky and self.skyHidden ~= hideSky then
		self.sky.skyWash.hidden = hideSky
		self.sky.skyGlow.hidden = hideSky
		self.skyHidden = hideSky
	end
	local _, refs = self.workspace:update(data)
	self.refs = refs
	if refs.preview then self:showPreview(refs.preview) end
end

-- The rendered project goes into the preview host once per change.
function Controller:showPreview(view)
	if view == self.previewView and self.renderedPreviewContent == self.previewContent then return end
	if self.previewContent or self.renderedPreviewContent then view.content = self.previewContent end
	self.previewView, self.renderedPreviewContent = view, self.previewContent
end

function Controller:createWindow()
	self.ns = self.ns or require("ns")
	local ns = self.ns
	assert(ns.Preview, "Lua Studio requires the iOS runtime. Use make ipad-run, or make ios-run APP=studio for the iPhone Simulator.")
	DataModel.bind(self.store)
	-- A phone runs the project full screen under the Studio capsule; the
	-- iPad lays the workspace out in columns.
	if ns.idiom == "phone" then self.phone = PhoneController.new(self, ns) end
	self.catalog = self.catalog or Catalog.new(ns, require("Git"), ns._readFile)
	self.device = self.device or Device.new(ns)
	self.sheets = self.sheets or SheetController.new(ns)
	self.github = self.github or GitHubController.new(self, self.device.github)
	self.projects = self.catalog:list()
	self.actions = self:workspaceActions()
	self.showcase = showcase(ns._readFile)
	if self.showcase and self.projects[1] then
		assert(self:openProject(self.projects[1].id))
		self:reloadPreview()
	end
	if self.phone then return ns.Window(self.phone:windowConfig()) end
	local config, refs = xml.renderFile("apps/studio/views/layouts/Window.etlua", {canvas = Theme.canvas}, ns)
	self.sky, self.skyHidden = refs, false
	self.workspace = Template.new(refs.workspace, "apps/studio/views/sections/Workspace.etlua", ns)
	self:render()
	self:showLatestTurn()
	return ns.Window(config)
end

function Controller:showLatestTurn()
	if self.phone then return self.phone:showLatestTurn() end
	if self.refs and self.refs.transcriptScroll then self.refs.transcriptScroll:scrollTo("bottom", false) end
end

function Controller:showSheet(kind, data)
	self.chat:stopDictation()
	self.sheetKind, self.sheetData = kind, data
	data.actions = self.actions
	self.sheets:present(kind, data)
end

function Controller:updateSheet(message)
	self.sheetData.message = message or ""
	self.sheets:update(self.sheetData)
end

function Controller:closeSheet()
	self.sheets:close()
	self.sheetData, self.sheetKind = nil, nil
end

function Controller:showSettings()
	local key = self.device.credentials.read()
	local appwrite = self.device.appwrite:load()
	self:showSheet("Settings", {title = "Settings", keyDraft = "", hasKey = key ~= nil,
		modelIdDraft = self.model and self.model.modelId, message = "",
		appwriteEndpoint = appwrite and appwrite.endpoint or Connection.endpoint,
		appwriteProject = appwrite and appwrite.project or "", appwriteKeyDraft = "", hasAppwrite = appwrite ~= nil})
end

-- Saves the Appwrite connection; an empty key field keeps the saved key, so
-- the endpoint or project can change without typing it again.
function Controller:saveAppwrite()
	local data, saved = self.sheetData, self.device.appwrite:load()
	local key = data.appwriteKeyDraft
	if not key:match("%S") and saved then key = saved.key end
	local connection, err = self.device.appwrite:save({endpoint = data.appwriteEndpoint, project = data.appwriteProject, key = key})
	if connection then
		data.appwriteEndpoint, data.appwriteProject, data.appwriteKeyDraft, data.hasAppwrite =
			connection.endpoint, connection.project, "", true
	end
	self:updateSheet(connection and "Appwrite project saved in Keychain." or err)
end

function Controller:clearAppwrite()
	local ok, err = self.device.appwrite:clear()
	if ok then self.sheetData.appwriteKeyDraft, self.sheetData.hasAppwrite = "", false end
	self:updateSheet(ok and "Appwrite connection removed." or err)
end

function Controller:showNewProject(template)
	local templates, index = self.catalog:templates(), 0
	for i, entry in ipairs(templates) do if entry.id == template then index = i - 1 end end
	self:showSheet("Project", {title = "New Project", projectName = "", templateIndex = index, templates = templates, message = ""})
end

function Controller:createProject()
	local data = self.sheetData
	if self.github and self.github.busy then self:updateSheet("Finish or cancel the GitHub operation first"); return nil end
	if self.session then
		local saved, err = self.session:saveDrafts()
		if not saved then self:updateSheet("Save or undo your edits first: " .. tostring(err)); return nil, err end
	end
	local template = self.catalog:templates()[(data.templateIndex or 0) + 1]
	local created, err = self.catalog:create(data.projectName, template and template.id)
	if not created then self:updateSheet(err); return nil, err end
	-- Catalog creation has already initialized Git; reopen through the same
	-- path as every project so the controller owns just one repository handle.
	created.workspace.versions:close()
	self:closeSheet()
	return self:openProject(created.id)
end

function Controller:showDeleteProject()
	if not self.activeProject then return end
	if self.github and self.github.busy then self.status = "Finish or cancel the GitHub operation first"; self:render(); return nil end
	self.chat:stopDictation()
	local id = self.activeProject.id
	return self.ns.confirm({title = 'Delete “' .. self.activeProject.title .. '”?',
		message = "This removes its source, unsaved edits, local data and Git history from this iPad. The GitHub copy stays intact.",
		destructive = "Delete Project", cancel = "Cancel",
		action = DataModel.bound(self.store, function() return self:deleteProject(id) end)})
end

function Controller:deleteProject(id)
	DataModel.bind(self.store)
	if not self.activeProject or id ~= self.activeProject.id then return nil end
	if self.github and self.github.busy then self.status = "Finish or cancel the GitHub operation first"; self:render(); return nil end
	self.chat:stop()
	local ok, err = self.catalog:delete(self.activeProject.id)
	if not ok then self.status = "Delete failed: " .. tostring(err); self:render(); return nil, err end
	self.model:delete()
	return self:returnToProjects("Project deleted")
end

-- Both exits release the live project and rebuild actions for the refreshed catalog.
function Controller:returnToProjects(message)
	if self.phone then self.phone:closeConversation() end
	self.versions:close()
	self.preview:close()
	self.session, self.model, self.projectWorkspace, self.versions, self.activeProject, self.preview = nil, nil, nil, nil, nil, nil
	self.previewContent, self.previewView, self.renderedPreviewContent = nil, nil, nil
	self.chat = ChatController.new()
	self.projects = self.catalog:list()
	self.status = message
	self.actions = self:workspaceActions()
	self:render()
	return true
end

function Controller:showCatalog(kind)
	local items
	if kind == "Templates" then
		items = {
			{title = "Blank App", detail = "A native screen with a Lapis model, controller and etlua views.", icon = "doc.badge.plus", button = "Create…", action = "newBlank"},
			{title = "Habit Tracker", detail = "Start from Today, Stats, Settings and local app data.", icon = "checklist", button = "Create…", action = "newHabit"},
		}
	elseif kind == "Examples" then
		items = {}
		for _, project in ipairs(self.projects) do
			table.insert(items, {title = project.title, detail = project.bundleId, icon = project.icon,
				button = "Open", action = "openProject_" .. project.id})
		end
	else
		items = {
			{title = "Git", detail = "Local commits and project history. Included and active.", icon = "point.3.connected.trianglepath.dotted"},
			{title = "Speech", detail = "System dictation. Microphone and speech access are requested when you start dictation.", icon = "mic"},
			{title = "UIKit", detail = "Native Apple controls supplied by the host. New native plugins need a host build.", icon = "square.stack.3d.up"},
		}
	end
	self:showSheet("Catalog", {title = kind, items = items})
end

function Controller:shareProject()
	self.chat:stopDictation()
	local ok, err = self.session:saveDrafts()
	if ok then ok, err = Export.share(self.ns, self.activeProject, self.model.files) end
	if not ok then self.status = tostring(err); self:render() end
	return ok, err
end

function Controller:sendMessage()
	local ok, err, code = self.chat:send()
	if not ok then
		self.status = tostring(err)
		if code == "credentials" then self:showSettings() end
		self:render()
	end
	return ok, err
end

function Controller:showProjects()
	if not self.session then return true end
	if self.github and self.github.busy then return end
	local ok, err = self.session:saveDrafts()
	if not ok then self.status = tostring(err); self:render(); return nil, err end
	self.chat:stop()
	return self:returnToProjects()
end

function Controller:workspaceActions()
	local actions = {
		showProjects = function() return self:showProjects() end,
		reloadPreview = function() return self:reloadPreview() end,
		saveSource = function() return self:saveSource() end,
		editSource = function(text)
			if self.chat.agent.busy then return end
			local ok, err = self.model:edit(PREFIX .. self.selectedFile, text)
			if not ok then self.status = err; self:render() end
		end,
		commitProject = function()
			return self:commitProject(self.commitDraft ~= "" and self.commitDraft or Git.defaultMessage)
		end,
		editCommitMessage = function(text) self.commitDraft = text end,
		showChat = function() self.mode = "chat"; self:render() end,
		selectFile = function(_, _, row)
			if not (row and row.id) then return end
			self.chat:stopDictation()
			self.mode = "code"
			self:selectFile(row.id)
		end,
		openProjectRow = function(_, _, row) if row and row.id then return self:openProject(row.id) end end,
		editDraft = function(text) self.chat.draft = text end,
		sendMessage = function() return self:sendMessage() end,
		composerCommand = function(command) if command == "submit" then return self:sendMessage() end end,
		removeAttachments = function() self.chat.attachments = {}; self:render() end,
		attachContext = function()
			self.chat:stopDictation()
			self.device.importText(DataModel.bound(self.store, function(files, err)
				if files then local ok; ok, err = self.chat:attachFiles(files) end
				if err then self.status = err; self:render() end
			end))
		end,
		toggleDictation = function()
			local ok, err = self.chat:toggleDictation()
			if not ok and err then self.status = err; self:render() end
		end,
		stopAgent = function() self.chat:stop() end,
		newConversation = function() self.chat:newConversation() end,
		undoChange = function()
			local ok, err = self.session:undo()
			if ok then self:reloadPreview() else self.status = err; self:render() end
		end,
		showGitHub = function() self.github:show() end,
		editGitHubToken = function(value) self.github:edit("tokenDraft", value) end,
		editGitHubOwner = function(value) self.github:edit("owner", value) end,
		editGitHubRepository = function(value) self.github:edit("repository", value) end,
		editGitHubBranch = function(value) self.github:edit("branch", value) end,
		editGitHubPrivate = function(value) self.github:edit("private", value) end,
		editGitHubName = function(value) self.github:edit("name", value) end,
		editGitHubEmail = function(value) self.github:edit("email", value) end,
		signInGitHub = function() return self.github:browserSignIn() end,
		connectGitHub = function() return self.github:connect() end,
		disconnectGitHub = function() return self.github:disconnect() end,
		createGitHubRepository = function() return self.github:link(true, true) end,
		linkGitHubRepository = function() return self.github:link(false) end,
		publishGitHub = function() return self.github:publish() end,
		cancelGitHub = function() self.github:cancel() end,
		showSettings = function() self:showSettings() end,
		showTemplates = function() self:showCatalog("Templates") end,
		showExamples = function() self:showCatalog("Examples") end,
		showPlugins = function() self:showCatalog("Plugins") end,
		newProject = function() self:showNewProject() end,
		showDeleteProject = function() return self:showDeleteProject() end,
		newBlank = function() self:showNewProject("StarterApp") end,
		newHabit = function() self:showNewProject("HabitTracker") end,
		closeSheet = function() self:closeSheet() end,
		editProjectName = function(text) self.sheetData.projectName = text end,
		chooseTemplate = function(index) self.sheetData.templateIndex = index end,
		createProject = function() return self:createProject() end,
		editKey = function(text) self.sheetData.keyDraft = text end,
		editModel = function(text) self.sheetData.modelIdDraft = text end,
		saveCredential = function()
			local ok, err = self.device.credentials.save(self.sheetData.keyDraft)
			if ok then self.sheetData.keyDraft, self.sheetData.hasKey = "", true end
			self:updateSheet(ok and "API key saved in Keychain." or err)
		end,
		clearCredential = function()
			local ok, err = self.device.credentials.clear()
			if ok then self.sheetData.keyDraft, self.sheetData.hasKey = "", false end
			self:updateSheet(ok and "Saved API key removed." or err)
		end,
		editAppwriteEndpoint = function(text) self.sheetData.appwriteEndpoint = text end,
		editAppwriteProject = function(text) self.sheetData.appwriteProject = text end,
		editAppwriteKey = function(text) self.sheetData.appwriteKeyDraft = text end,
		saveAppwrite = function() self:saveAppwrite() end,
		clearAppwrite = function() self:clearAppwrite() end,
		saveModel = function()
			local ok, err = self.session:setModel(self.sheetData.modelIdDraft)
			self:updateSheet(ok and "Model saved." or err)
			self:render()
		end,
		shareProject = function() return self:shareProject() end,
		showExport = function() self:showSheet("Export", {title = "Export Project", projectTitle = self.activeProject.title}) end,
		exportProject = function() self:closeSheet(); return self:shareProject() end,
		toggleAppearance = function()
			self.previewPane:toggleAppearance()
			self:render()
		end,
		previewPortrait = function() self.previewPane.landscape = false; self:render() end,
		previewLandscape = function() self.previewPane.landscape = true; self:render() end,
		toggleZoom = function() self.previewPane:toggleZoom(); self:render() end,
	}
	for _, panel in ipairs(Rail.panels) do
		actions["showPanel_" .. panel.id] = function() self.panel = panel.id; self:render() end
	end
	for _, choice in ipairs(Projects.iconChoices) do actions["selectProjectIcon_" .. choice.id] = function() self:selectProjectIcon(choice) end end
	for _, project in ipairs(self.projects or {}) do
		project.action = "openProject_" .. project.id
		actions[project.action] = function()
			if self.sheetKind then self:closeSheet() end
			return self:openProject(project.id)
		end
	end
	for _, suggestion in ipairs(self.chat.model.suggestions) do
		actions[suggestion.action] = function() self.chat.draft = suggestion.prompt; self:render() end
	end
	for name, action in pairs(actions) do actions[name] = DataModel.bound(self.store, action) end
	if self.phone then self.phone:extendActions(actions, function(action) return DataModel.bound(self.store, action) end) end
	return actions
end
return Controller
