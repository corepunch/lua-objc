local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local Model = require("data.model")
local BookScores = require("apps.adventure-arena.models.BookScores")
local GameCenter = require("apps.adventure-arena.services.GameCenter")
local JsonDocument = require("apps.adventure-arena.services.JsonDocument")
local Store = require("apps.adventure-arena.Store")
local Words = require("apps.adventure-arena.services.Words")
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")
local PageHost = require("apps.adventure-arena.controllers.PageHost")
local OnboardingController = require("apps.adventure-arena.controllers.OnboardingController")
local ReadingSettingsController = require("apps.adventure-arena.controllers.ReadingSettingsController")
local SessionController = require("apps.adventure-arena.controllers.SessionController")
local Template = require("ui.template")
local xml = require("ui.xml")

local VIEWS = "apps/adventure-arena/views/"
local DOCUMENTS = {
	saves = "adventure-arena/saves.json",
	reading = "adventure-arena/reading.json",
	onboarding = "adventure-arena/onboarding.json",
}

local Controller = {}
Controller.__index = Controller

function Controller.new(options)
	options = options or {}
	local ns = options.ns or require("ns")
	local readFile = ns._readFile
	local sessionModel = options.sessionModel or Session.new {
		engineFactory = options.engineFactory or function(game, seed)
			return ZILRuntime.new(game, readFile, seed)
		end,
	}
	local self = setmetatable({ ns = ns, sessionModel = sessionModel }, Controller)
	local language = Words.language(options.language)
	local function resources() return Words.load(language) end
	self.resources = resources
	local function mountTemplate(host, template)
		return Template.new(host, VIEWS .. template .. ".etlua", ns, resources)
	end
	-- Headless test runs never read or write the reader's real library.
	local function document(name)
		if rawget(_G, "__headless") then return {} end
		return JsonDocument.new(ns, name)
	end
	-- The store the models read: the catalog, the saves and the reader's
	-- settings, loaded from and written to their documents.
	local documents = options.documents or {}
	self.store = Store.new {
		games = options.games,
		language = language,
		documents = {saves = documents.saves or document(DOCUMENTS.saves), reading = documents.reading or document(DOCUMENTS.reading)},
	}
	self.gameCenter = GameCenter.new(options.gameCenter or ns.gameCenter, resources().leaderboardId)
	self.readingOptions = ReadingSettingsController.new {
		mountTemplate = mountTemplate,
		onChange = function() self.sessionController:applyReadingSettings() end,
	}
	local function push(template, data)
		return self:push(template, data)
	end
	-- What only the window can do for a page (pages/*.lua reads these as
	-- `self.app`).
	self.pages = PageHost.new(ns, {
		push = function(id, state) return self:pushPage(id, state) end,
		back = function() return self:back() end,
		openCatalogPage = function(id) return self:openCatalogPage(id) end,
		openLeaderboard = function() return self:openLeaderboard() end,
		openSession = function(id, fresh) return self.sessionController:show(id, fresh) end,
		openGuide = function() self.onboarding:openGuide(self.window) end,
		mountReadingOptions = function(host) self:mountReadingOptions(host) end,
		resources = resources,
	})
	local function back() return self:back() end
	self.sessionController = SessionController.new {
		model = sessionModel,
		language = language,
		push = push,
		back = back,
		ns = ns,
		readingOptions = self.readingOptions,
		resources = resources,
		haptics = options.haptics or require("ui.haptics"),
		-- Dictation is the Speech plugin (src/plugins/speech), which the iOS
		-- hosts link; elsewhere the composer offers no microphone.
		speech = options.speech or (function()
			local ok, Speech = pcall(require, "Speech")
			return ok and Speech or nil
		end)(),
		after = options.after or function(seconds, callback)
			if type(ns.async) ~= "function" then return end
			ns.async(function()
				ns.sleep(seconds)
				callback()
			end)
		end,
		onClose = function() self.pages:refresh() end,
		onScore = function() self.gameCenter:update(BookScores:total()) end,
		renderTemplate = function(template, data)
			return self:render(template, data)
		end,
		mountTemplate = mountTemplate,
		presentSheet = function(sheet, detents, onDismiss, presentationStyle)
			return ns.presentSheet(sheet, { parent = self.window, detents = detents, onDismiss = onDismiss, presentationStyle = presentationStyle })
		end,
		dismissSheet = function(sheet)
			if sheet then return ns.dismiss(sheet) end
		end,
	}
	self.onboarding = options.onboarding or OnboardingController.new {
		store = documents.onboarding or document(DOCUMENTS.onboarding),
		language = language,
		resources = resources,
		ns = ns,
		presentSheet = function(sheet, detents)
			return ns.presentSheet(sheet, { parent = self.window, detents = detents })
		end,
		dismissSheet = function(sheet)
			if sheet then return ns.dismiss(sheet) end
		end,
		openSession = function(id, fresh) return self.sessionController:show(id, fresh) end,
	}
	self.mountTemplate = mountTemplate
	return self
end

-- Render a page or sheet with the app resources.
function Controller:render(template, data)
	local withWords = { resources = self.resources() }
	for key, value in pairs(data) do withWords[key] = value end
	return xml.renderFile(VIEWS .. template .. ".etlua", withWords, self.ns)
end

function Controller:push(template, data)
	local page, refs = self:render(template, data)
	self.navigation:push(page)
	return page, refs
end

-- A page of a route pushed on the navigation stack that is showing.
function Controller:pushPage(id, state)
	local page, refs = self.pages:render(id, state)
	self.navigation:push(page)
	return page, refs
end

function Controller:back()
	self.sessionController:cancelDictation()
	self.navigation:pop()
end

function Controller:openCatalogPage(id)
	if id == "create" then return self:push("pages/Create", {}) end

	local template, data
	if id == "search" then
		template, data = "pages/Search", self.pages:data("search")
	else
		assert(id == "settings", "unknown catalog page")
		template, data = "layouts/CatalogPage", { title = self.resources().settings, actions = {} }
	end
	data.actions.closeCatalogPage = function()
		if id == "settings" then
			self.readingOptions:unmount(self.catalogReadingOptions)
			self.catalogReadingOptions, self.readingHost = nil, nil
		end
		self.pages:unmount(id)
	end
	local _, refs = self:push(template, data)
	self.pages:mount(id, refs.catalogContent)
end

function Controller:renderHome(template)
	local page = self.pages:page("discover")
	local config, refs = self:render(template, {
		actions = self.pages:actions("discover", page),
	})
	self.navigation = refs.navigation
	self.pages:mount("discover", refs.discoverContent)
	return config
end

function Controller:openLeaderboard()
	Model.bind(self.store)
	local score = BookScores:total()
	self.gameCenter:open(score, function()
		self:push("pages/LeaderboardUnavailable", {
			score = string.format(self.resources().totalBookScore, score),
		})
	end)
end

-- The reading options are shared with the in-book sheet: mounted once per
-- host the Settings page draws.
function Controller:mountReadingOptions(host)
	if not host or self.readingHost == host then return end
	self.readingOptions:unmount(self.catalogReadingOptions)
	self.readingHost = host
	self.catalogReadingOptions = self.readingOptions:mount(host, true)
end

function Controller:home()
	self:renderHome("layouts/Home")
	return self.navigation
end

function Controller:createWindow()
	self.window = self.ns.Window(self:renderHome("layouts/Window"))
	self.gameCenter:update(BookScores:total())
	self.gameCenter:start()
	-- Headless runs drive the tour themselves; a live launch shows it once.
	if not rawget(_G, "__headless") and self.onboarding:needed() then
		self.onboarding:open(self.window)
	end
	return self.window
end

return Controller
