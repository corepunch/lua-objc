local Root = require("apps.studio.Controller")
local Model = require("data.model")
local Device = require("apps.studio.services.Device")

local Gallery = setmetatable({}, {__index = Root})
Gallery.__index = Gallery

local HABIT = "HabitTracker"
local VIEW = "views/Today.etlua"
local PROMPT = "Add a weekly chart for my habits."
local CHAT_REQUEST = "Rename Today to My Habits. Keep the checklist and weekly progress as they are."
local CHAT_REPLY = "The main screen now says My Habits. Your checklist still updates the daily completion count, and the Stats tab still shows your week. You can try it in the live preview."
local CHAT_FOLLOWUP = "How do I check my progress for the week? I want to see how consistent I've been."
local STATS_REPLY = "Open Stats and look for This Week below the streak and daily count. The chart gives you a quick view of your week. To check off another habit, go back to Today and tap its switch."
local GAMES = {platformer = "Platformer", racing = "Racing"}

function Gallery.new()
	return setmetatable(Root.new(), Gallery)
end

function Gallery:resetHeading()
	local ns = self.ns
	local document = HABIT .. "/" .. VIEW
	if ns._documentExists(document) then
		assert(ns._documentWrite(document, assert(ns._readFile("apps/studio/Documents/" .. document))))
	end
end

function Gallery:captureChat(scene, window, at)
	local ns = self.ns
	local full = scene:match("^chat%-full%-") ~= nil
	local tested = scene == "chat-compact-tested" or scene == "chat-full-tested"
	local compact = at or scene:match("^chat%-compact%-") ~= nil
	scene = tested and "chat-reply" or scene:gsub("^chat%-compact%-", "chat-"):gsub("^chat%-full%-", "chat-")
	local path = "demo/playground/" .. VIEW
	if not at then self:resetHeading() end
	local reply, count
	local device = Device.new(ns)
	device.credentials.read = function() return "offline-capture" end
	device.transport = function(_, _, nextMessage)
		if scene == "chat-sent" then return function() end end
		count = (count or 0) + 1
		local message = {content = reply}
		if count == 1 and scene ~= "chat-followup" then
			local edit, changes = self.model.files[path]:gsub('text="Today"', 'text="My Habits"', 1)
			assert(changes == 1, "The original heading must exist")
			message = {tool_calls = {{id = "rename-heading", ["function"] = {name = "applyFiles",
				arguments = ns._jsonEncode({files = {{path = path, content = edit}}})}}}}
		end
		local cancelled = false
		ns._timerAfter(.25, function()
			if not cancelled then nextMessage({choices = {{message = message}}}) end
		end)
		return function() cancelled = true end
	end
	self.device = device
	assert(self:openProject(HABIT))
	local workspace = self.model
	if at or not self.phone then
		workspace:message("user", "Let’s make a habit tracker with a daily checklist and weekly progress.")
		workspace:message("agent", "The checklist is running in the preview. Switch to Stats to see your week.")
	elseif scene == "chat-followup" then
		self:selectFile(VIEW)
		self:editHeading()
		workspace:message("user", CHAT_REQUEST)
		workspace:message("agent", CHAT_REPLY)
	else
		workspace:message("user", "Let's build a small habit tracker for movement, reading, water, and journaling. I want to see my progress for the week.")
		workspace:message("agent", "The checklist is ready in the preview. Each habit has a switch, the progress bar fills as you go, and the Stats tab shows the week at a glance.")
		workspace:message("user", "Can we make the checklist easier to scan? I'd like today's completion count above the habits, where I can see it right away.")
		workspace:message("agent", "The completion count is now above the checklist. Each row has its own icon and a short description, so you can find the habit you want at a glance.")
	end
	self:openPrompt(scene == "chat-draft" and not compact and CHAT_REQUEST or "")
	if self.phone then
		local presenter = assert(window.rootViewController.presentedViewController)
		local sheet = assert(presenter.sheetPresentationController)
		sheet.selectedDetentIdentifier = compact and "com.apple.UIKit.medium" or "com.apple.UIKit.large"
	end
	if scene == "chat-draft" then ns._captureInternal(); return end

	-- The scripted provider applies a real source edit through the normal agent.
	-- Chat bubbles, preview state, and the change card all come from the app.
	local agent = self.chat.agent
	local changed = agent.changed
	agent.changed = function()
		changed()
		if agent.pending then return self.actions.approveChanges() end
		if agent.busy then return end
		assert(self.model.files[path]:find('text="My Habits"', 1, true))
		assert(self.model:transcript():find(reply, 1, true), "The requested reply must be visible")
		if tested then
			local running = assert(self.preview.controller)
			local before = running.refs.todayCount.text
			running:toggle("move")
			assert(self:reloadPreview())
			assert(self.preview.controller.refs.todayCount.text ~= before, "The running habit tracker must update")
		end
		if at then
			at(1.05, function() self.phone:closeConversation() end)
			at(2.15, function()
				local running = assert(self.preview.controller)
				local before = running.refs.todayCount.text
				running:toggle("move")
				assert(self:reloadPreview())
				assert(self.preview.controller.refs.todayCount.text ~= before, "The running habit tracker must update")
			end)
		elseif full then
			self.phone:closeConversation()
			ns._timerAfter(.45, ns._captureInternal)
		elseif self.phone then
			ns._captureInternal()
		else
			ns._timerAfter(.35, ns._captureInternal)
		end
	end
	if at then
		reply = "Done. My Habits is live in the preview. Your checklist and weekly progress are intact."
		at(.38, function() self:openPrompt("Rename Today") end)
		at(.72, function() self:openPrompt("Rename Today to My Habits.") end)
		at(1.12, function() self:openPrompt(CHAT_REQUEST) end)
		at(1.49, function() assert(self:sendMessage()) end)
		return
	end
	reply = scene == "chat-followup" and STATS_REPLY or CHAT_REPLY
	self:openPrompt(scene == "chat-followup" and CHAT_FOLLOWUP or CHAT_REQUEST)
	assert(self:sendMessage())
	if scene == "chat-sent" then ns._captureInternal() end
end

function Gallery:openGame(scene)
	local title = assert(GAMES[scene])
	for _, project in ipairs(self.catalog:list()) do
		if project.title == title then return assert(self:openProject(project.id)) end
	end
	local project = assert(self.catalog:create(title, title))
	project.workspace.versions:close()
	return assert(self:openProject(project.id))
end

function Gallery:openSource()
	self.actions.selectFile(nil, nil, {id = VIEW})
	if self.phone then self.phone:showCode() end
end

function Gallery:openPrompt(text)
	self.actions.editDraft(text)
	self:render()
	if self.phone then self.phone:openConversation() end
end

function Gallery:showScene(scene)
	if scene == "projects" then return end
	if scene == "templates" then
		self:showNewProject("Platformer")
		self.actions.editProjectName("Sky Hop")
		self:updateSheet("")
		return
	end
	if GAMES[scene] then self:openGame(scene); return end
	assert(self:openProject(HABIT))
	if scene == "stats" then self.preview.controller.refs.tabs:selectTab(1) end
	if scene == "prompt" then self:openPrompt(PROMPT) end
	if scene == "source" then self:openSource() end
end

function Gallery:editHeading()
	local path = "demo/playground/" .. VIEW
	local source = assert(self.model.files[path])
	local edited, changes = source:gsub('text="Today"', 'text="My Habits"', 1)
	assert(changes == 1, "The original heading must exist")
	self.actions.editSource(edited)
	assert(self.actions.reloadPreview())
	assert(self.ns._documentRead(HABIT .. "/" .. VIEW):find('text="My Habits"', 1, true))
	if self.phone then self.phone:closeConversation() else self.actions.showChat() end
end

local GAME_EDITS = {
	platformer = {
		file = "controllers/StageController.lua",
		from = '"#9fd6f2"', to = '"#FFD3A6"',
		prompt = "Give this platformer a sunset sky.", reply = "The sunset is live in the preview.",
	},
	racing = {
		file = "models/Level.lua", from = '"raceCarRed"', to = '"raceCarWhite"',
		prompt = "Paint my race car white.", reply = "The white car is ready in the preview.",
	},
}

function Gallery:gameEdit(name)
	local edit = assert(GAME_EDITS[name])
	local path = "demo/playground/" .. edit.file
	local source = assert(self.model.files[path])
	local first, last = assert(source:find(edit.from, 1, true))
	return path, source:sub(1, first - 1) .. edit.to .. source:sub(last + 1)
end

function Gallery:capturePlatformerCover()
	self:openGame("platformer")
	if not self.phone then self.actions.previewLandscape() end
	local file = "controllers/StageController.lua"
	local source = assert(self.ns._readFile("apps/studio/Documents/Games/Platformer/" .. file))
	local fieldOfView = self.phone and 45 or 56
	local closeup = source:gsub("return StageController",
		string.format("StageController.CAMERA = {fieldOfView = %d, lift = .7}\nreturn StageController", fieldOfView))
	assert(self.model:edit("demo/playground/" .. file, closeup))
	assert(self:reloadPreview())
	local game = assert(self.preview.controller)
	game.input:key("q", true)
	self.ns._timerAfter(.45, function()
		game.input:key("q", false)
		game:tap()
		self.ns._timerAfter(self.phone and .22 or .34, self.ns._captureInternal)
	end)
end

function Gallery:recordGameChat(name, at)
	local ns, edit = self.ns, GAME_EDITS[name]
	local path, content = self:gameEdit(name)
	local agent = self.chat.agent
	local calls = 0
	agent.transport = function(_, _, nextMessage)
		calls = calls + 1
		local message = {content = edit.reply}
		if calls == 1 then
			message = {tool_calls = {{id = "edit-game", ["function"] = {name = "applyFiles",
				arguments = ns._jsonEncode({files = {{path = path, content = content}}})}}}}
		end
		ns._timerAfter(.25, function() nextMessage({choices = {{message = message}}}) end)
		return function() end
	end
	self.device.credentials.read = function() return "offline-capture" end
	self:openPrompt("")
	at(.40, function() self:openPrompt(edit.prompt) end)
	at(.82, function() assert(self:sendMessage()) end)
	at(1.45, function() assert(self.actions.approveChanges()) end)
	at(2.42, function()
		assert(self.model.files[path] == content, "The preview must have the edited game")
		self.phone:closeConversation()
		if name == "racing" then self.preview.controller.input:key("up", true) end
	end)
end

function Gallery:record(sync, gameScene, window)
	local ns = self.ns
	local function at(time, action)
		ns._timerAfter(time, Model.bound(self.store, function()
			local ok, err = xpcall(action, debug.traceback)
			if not ok then
				assert(ns._documentWrite("gallery-error.txt", err))
				io.stderr:write(err, "\n")
			end
		end))
	end
	local function write(suffix)
		local file = assert(io.open(sync .. suffix, "w"))
		file:write("Luapp")
		file:close()
	end
	local function playPlatformer(game)
		game.input:key("right", true)
		at(0.23, function() game:tap() end)
		at(0.51, function() game.input:key("right", false) end)
		at(1.12, function() game:tap() end)
		at(1.37, function() game.input:key("q", true) end)
		at(1.88, function() game.input:key("q", false) end)
		at(2.42, function() game:tap() end)
	end
	local function timeline()
		write(".playing")
		if gameScene == "store-tracker" then
			at(2.7, function() self:captureChat("chat-reply", window, at) end)
			at(11.2, function() self.actions.showGitHub() end)
			at(16.0, function() write(".done") end)
			return
		end
		if gameScene then
			local game = self.preview.controller
			game:restart()
			at(.18, function()
				if gameScene:match("^platformer") then playPlatformer(game)
				else game.input:key("up", true) end
			end)
			if gameScene:match("%-chat$") then
				at(2.8, function() self:recordGameChat(gameScene:match("^(%a+)"), at) end)
				at(11.0, function() write(".done") end)
			else
				at(7.5, function() write(".done") end)
			end
			return
		end
		at(0.65, function() self.preview.controller:toggle("water") end)
		at(2.35, function() self.preview.controller.refs.tabs:selectTab(1) end)
		at(4, function()
			self:openGame("platformer")
			playPlatformer(self.preview.controller)
		end)
		at(8, function()
			self:openGame("racing")
			local game = self.preview.controller
			game.input:key("up", true)
		end)
		at(13, function()
			assert(self:openProject(HABIT))
			self:openPrompt("")
			at(0.35, function() self:openPrompt("Add a weekly chart") end)
			at(0.9, function() self:openPrompt(PROMPT) end)
		end)
		at(17.5, function() self:openSource() end)
		at(21, function() self:editHeading() end)
		at(24, function() write(".done") end)
	end
	local function waitForRecording(attempt)
		local file = io.open(sync .. ".go", "r")
		if file then
			file:close()
			timeline()
		elseif attempt < 120 then
			at(0.1, function() waitForRecording(attempt + 1) end)
		end
	end
	if gameScene == "store-tracker" then
		self:resetHeading()
		assert(self:openProject(HABIT))
	elseif gameScene then
		local name = assert(gameScene:match("^(%a+)"))
		self:openGame(name)
		local edit = GAME_EDITS[name]
		local path = "demo/playground/" .. edit.file
		local baseline = assert(ns._readFile("apps/studio/Documents/Games/" .. GAMES[name] .. "/" .. edit.file))
		if self.model.files[path] ~= baseline then
			assert(self.model:edit(path, baseline))
			assert(self:reloadPreview())
		end
		if gameScene:match("%-edited$") then
			local _, content = self:gameEdit(name)
			assert(self.model:edit(path, content))
			assert(self:reloadPreview())
		end
	else
		assert(self:openProject(HABIT))
	end
	at(0.4, function()
		write(".ready")
		waitForRecording(0)
	end)
end

function Gallery:createWindow()
	local window = Root.createWindow(self)
	local ns, scene = self.ns, os.getenv("LUAPP_GALLERY_SCENE")
	ns._timerAfter(0.45, Model.bound(self.store, function()
		local ok, err = xpcall(function()
			if scene == "preview" or scene:match("^preview%-") then
				self:record(assert(os.getenv("LUAPP_GALLERY_SYNC")), scene:match("^preview%-(.+)$"), window)
			elseif scene == "platformer-cover" then
				self:capturePlatformerCover()
			elseif scene == "racing-cover" then
				self:openGame("racing")
				self.actions.previewLandscape()
				local input = self.preview.controller.input
				ns._timerAfter(4.55, function() input:key("up", true) end)
				ns._timerAfter(5.4, ns._captureInternal)
			elseif scene == "ipad-habit-chat" then
				assert(not self.phone, "The Habit Tracker gallery shot needs the iPad workspace")
				self:captureChat("chat-reply", window)
			elseif scene:match("^chat%-") then
				self:captureChat(scene, window)
			else
				self:showScene(scene)
				if scene == "racing" then
					self.preview.controller.input:key("up", true)
					ns._timerAfter(3.5, ns._captureInternal)
				else
					ns._captureInternal()
				end
			end
		end, debug.traceback)
		if not ok then
			io.stderr:write(err, "\n")
			ns._documentWrite("gallery-error.txt", err)
		end
	end))
	return window
end

return Gallery
