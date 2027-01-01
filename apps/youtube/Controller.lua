local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")
local Model = require("data.model")
local App = require("data.app")
local Manifest = require("data.manifest")
local Store = require("apps.youtube.Store")
local Tab = require("apps.youtube.controllers.Tab")
local YouTube = require("apps.youtube.services.YouTube")
local Library = require("apps.youtube.services.Library")
local Shorts = require("apps.youtube.services.Shorts")
local ChannelUploads = require("apps.youtube.services.ChannelUploads")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Recommendations = require("apps.youtube.services.Recommendations")
local Discovery = require("apps.youtube.services.Discovery")
local DeleteAccount = require("apps.youtube.services.DeleteAccount")
local AccountRows = require("apps.youtube.services.AccountRows")
local LocalLibrary = require("apps.youtube.flows.LocalLibrary")
local Marks = require("apps.youtube.models.VideoMarks")
local Channels = require("apps.youtube.models.Subscriptions")
local Ratings = require("apps.youtube.models.VideoRatings")
local Preferences = require("apps.youtube.models.Preferences")

-- The app: its services and its account, the menu bar, the Settings and
-- Terms windows, and the browser windows, each a controllers/Tab. Pages are
-- routes (routes.lua, pages/); nothing here draws one.
local Controller = {}
Controller.__index = Controller

local APP = "apps/youtube/"
local VIEWS = APP .. "views/"
-- What an account keeps online. Each table is loaded whole once the account
-- is known; after that the models change the store and send the change.
local MODELS = {Channels, Ratings, require("apps.youtube.models.Playlists"), require("apps.youtube.models.PlaylistItems"),
	require("apps.youtube.models.SubscriptionGroups"), Preferences, require("apps.youtube.models.Dismissals"),
	(require("apps.youtube.models.RemoteHistory"))}

-- Keep the signed-in session in the app's persistent cookie store, never
-- the Keychain. Re-signing a local build must not change its session access.
local function sessionStore(project)
	local name = "video-browser.appwrite." .. project
	return {
		read = function() return ns.SessionCookies.get(name) end,
		write = function(value) return ns.SessionCookies.set(name, value) end,
		remove = function() return ns.SessionCookies.remove(name) end,
	}
end

function Controller.new(api, backend, library)
	local manifest = Manifest.load(APP .. "app.xml")
	library = library or Library.new(ns)
	local self = setmetatable({
		manifest = manifest, routes = require("apps.youtube.routes"),
		api = api or YouTube.configured(ns.http, ns.json_parse),
		store = Store(library:load(), library:loadHistory()),
		resources = xml.loadResources(APP .. "resources.xml"),
		tabs = {},
		-- Whether the account's rows are in the store: `generation` counts
		-- the loads, so a page knows rows it asked about are another account's.
		sync = {ready = false, generation = 0},
	}, Controller)
	if not backend then
		local spec = {secrets = sessionStore(manifest.backend.project)}
		for key, value in pairs(manifest.backend) do spec[key] = value end
		backend = App.backend(spec)
	end
	-- What a person saves is written by the remote models through this
	-- backend; it says when a write is answered.
	self.backend = Model.connect(backend)
	backend.changed = function(message) self:remoteChanged(message) end
	self.account = backend.account
	self.subscriptions = Subscriptions.new(self.api, Model.bound(self.store, function() return Channels:channelIds() end))
	-- The feed is shared by every window, so its requests are no window's.
	self.feedScope = ns.Scope.new()
	local resources = self.resources
	self.topics = {{id = "news", name = resources.interestNews}, {id = "music", name = resources.interestMusic},
		{id = "gaming", name = resources.interestGaming}, {id = "education", name = resources.interestEducation},
		{id = "science", name = resources.interestScience}, {id = "film", name = resources.interestFilm}}
	-- What every page reads as `self.app`, beside what its window adds.
	self.services = {
		documents = library, shorts = Shorts.new(self.api),
		discovery = Discovery.new(function(request, done)
			if self.api.http then return self.api.http(request, done) end
			done(nil)
		end, {
			{title = resources.discoveryNewsTitle, channel = resources.discoveryNewsChannel},
			{title = resources.discoveryScienceTitle, channel = resources.discoveryScienceChannel},
			{title = resources.discoveryIdeasTitle, channel = resources.discoveryIdeasChannel},
			{title = resources.discoveryGamesTitle, channel = resources.discoveryGamesChannel},
		}),
		recommendations = Recommendations.new(backend, ns.json_parse),
		subscriptions = {load = function(_, done, early)
			return ns.Scope.withScope(self.feedScope, function() return self.subscriptions:load(done, early) end)
		end},
		feed = function(channels) return Subscriptions.new(self.api, function() return channels end) end,
		uploads = function(channel, done) return ChannelUploads.load(self.api, channel, done) end,
		channelURL = YouTube.channelURL,
		account = function() return self.sync end,
		reloadAccount = function() self:reloadAccount() end,
		deleteAccount = function() DeleteAccount(backend, ns.json_parse) end,
		openSettings = function() self:openSettings() end,
		openPolicy = function() self:openAccountPolicy() end,
		agreementVersion = resources.accountAgreementVersion,
	}
	-- The YouTube service is the app's own field, so a harness that swaps
	-- it (scripts/youtube-benchmark) is what the pages then ask.
	setmetatable(self.services, {__index = function(_, name)
		if name == "api" then return self.api end
	end})
	return self
end

function Controller:activeTab()
	for _, tab in ipairs(self.tabs) do
		if tab.window.keyWindow then return tab end
	end
	for _, tab in ipairs(self.tabs) do
		if tab.window.visible then return tab end
	end
	return self.tabs[1]
end

function Controller:activeVideo()
	local tab = self:activeTab()
	if tab and tab.watching and tab.window.keyWindow then return tab.player end
end

function Controller:installCommands()
	local function videoAction(name)
		return function()
			local player = self:activeVideo()
			if player then player.actions[name]() end
		end
	end
	-- A menu item's state: whether it is enabled, and whether it is checked.
	local function markState(name)
		return Model.bound(self.store, function()
			local player = self:activeVideo()
			if not player then return false, false end
			if name == "bookmarked" then
				local mark = Marks:find(player.video.id)
				return true, mark ~= nil and mark.bookmarked == true
			end
			return self.sync.ready, Ratings:of(player.video.id) == name
		end)
	end
	-- Back and Forward act on the active window's own history.
	local function windowAction(name)
		return function()
			local active = self:activeTab()
			return active and active.actions[name]() or false
		end
	end
	local commands = xml.renderFile(VIEWS .. "layouts/Commands.etlua", {actions = {
		newTab = function() self:newTab(self:activeTab(), "") end,
		settings = function() self:openSettings() end,
		back = windowAction("back"), canGoBack = windowAction("canGoBack"),
		forward = windowAction("forward"), canGoForward = windowAction("canGoForward"),
		search = function()
			local active = self:activeTab()
			if active then active.actions.searchPage() end
		end,
		canSearch = function() return self:activeTab() ~= nil end,
		hasVideo = function() return self:activeVideo() ~= nil end,
		like = videoAction("like"),
		liked = markState("like"),
		dislike = videoAction("dislike"),
		disliked = markState("dislike"),
		bookmark = videoAction("bookmark"),
		bookmarked = markState("bookmarked"),
		copyLink = videoAction("copyLink"),
	}}, ns)
	ns.setCommands(commands)
end

-- Loads the rows of the account now signed in; the store's leave first. The
-- pages wait for them (pages/Route.lua).
function Controller:loadAccount()
	local sync = self.sync
	sync.generation = sync.generation + 1
	sync.ready, sync.error = false, nil
	if self.cancelLoad then self.cancelLoad() end
	self.cancelLoad = nil
	self.backend:forgetRows()
	self:libraryChanged()
	local generation = sync.generation
	local function loaded(message)
		if generation ~= sync.generation then return end
		self.cancelLoad = nil
		sync.ready, sync.error = message == nil, message
		self:libraryChanged()
		self:renderSettings(true)
	end
	if not self.account.user then return loaded("Connect to Appwrite to use your synced library.") end
	self.cancelLoad = AccountRows.load(self.backend, self.store, MODELS, Model.bound(self.store, loaded))
end

-- Retry: reach the server again when no account is known, then its rows.
function Controller:reloadAccount()
	if self.account.user then
		if self.sync.error then self:loadAccount() end
		return
	end
	self.backend:start(function() self:accountChanged() end)
end

local function accountProfile(user)
	if not user then return nil end
	if user.anonymous then return {name = "Account"} end
	return {name = user.name and user.name ~= "" and user.name or user.email or "Account"}
end

-- Another account, or none: its rows are loaded and the windows say who it is.
function Controller:accountChanged()
	self.user = self.account.user
	self:loadAccount()
	local profile = accountProfile(self.user)
	for _, tab in ipairs(self.tabs) do tab.navigation:updateAccount(profile) end
	self:renderSettings()
end

-- Asks every window's page again: what is kept on this Mac changed.
function Controller:refreshPages()
	for _, tab in ipairs(self.tabs) do tab:refresh() end
end

-- The account's rows changed in the store: the pages and the watch controls
-- that show them are drawn again.
function Controller:libraryChanged()
	for _, tab in ipairs(self.tabs) do tab:libraryChanged() end
end

-- The backend answered: a write, whose refusal `message` is undone in the
-- store already, or signing in or out, which moves to another account.
function Controller:remoteChanged(message)
	if self.account.user ~= self.user then self:accountChanged() end
	for _, tab in ipairs(self.tabs) do tab:remoteChanged(message) end
	if self.settings and message then
		self.settings.error = message
		self:renderSettings(true)
	end
end

function Controller:openAccountPolicy()
	if not self.accountPolicy then
		local scope = ns.Scope.new()
		local actions = {closePolicy = function()
			self.accountPolicy = nil
			scope:dispose()
		end}
		self.accountPolicy = ns.Scope.withScope(scope, function()
			local config = xml.renderFile(VIEWS .. "layouts/AccountPolicyWindow.etlua",
				{resources = self.resources, actions = actions}, ns)
			return ns.Window(config)
		end)
	end
	return ns.showWindow(self.accountPolicy)
end

-- Settings keeps a draft: nothing is saved until Save Discovery Settings.
function Controller:openSettings()
	if self.settings then
		if not _G.__headless then self.settings.window:show() end
		return self.settings.window
	end
	local settings = {scope = ns.Scope.new()}
	settings.actions = {
		closeSettings = function()
			if self.settings == settings then self.settings = nil end
			settings.scope:dispose()
		end,
		reviewPolicy = function() self:openAccountPolicy() end,
		historyPersonalization = function(value) settings.historyEnabled = value end,
		saveDiscovery = function()
			local selected = {}
			for _, topic in ipairs(self.topics) do
				if settings.interests[topic.name] then table.insert(selected, topic.name) end
			end
			self:saveDiscovery(settings, function()
				return Preferences:save({historyEnabled = settings.historyEnabled, interests = selected})
			end)
		end,
		resetDiscovery = function()
			if not self.sync.ready then return end
			local response = ns.Alert({title = "Reset Discovery Preferences?", parent = settings.window,
				message = "Clears interests, dismissed videos and synced watch history. Subscriptions, ratings and playlists stay.",
				buttons = {"Cancel", "Reset"}})
			if response == 2 then self:saveDiscovery(settings, function() return Preferences:reset() end) end
		end,
	}
	for _, topic in ipairs(self.topics) do
		settings.actions["interest-" .. topic.id] = function(value) settings.interests[topic.name] = value end
	end
	self.settings = settings
	ns.Scope.withScope(settings.scope, function()
		local config, refs = xml.renderFile(VIEWS .. "layouts/SettingsWindow.etlua",
			{resources = self.resources, actions = settings.actions}, ns)
		settings.window = ns.Window(config)
		settings.template = Template.new(refs.settingsBody, VIEWS .. "pages/settings/Settings.etlua", ns, function() return self.resources end)
	end)
	self:renderSettings(true)
	if not _G.__headless then settings.window:show() end
	return settings.window
end

-- `refresh` starts the draft again from the account's saved preferences.
function Controller:renderSettings(refresh)
	local settings = self.settings
	if not settings or not settings.template then return end
	if refresh or settings.owner ~= self.account.user or not settings.interests then
		local saved = Preferences:current()
		settings.owner, settings.historyEnabled, settings.interests = self.account.user, saved.historyEnabled, {}
		for _, topic in ipairs(saved.interests) do settings.interests[topic] = true end
	end
	settings.template:update({actions = settings.actions,
		topics = self.topics, historyEnabled = settings.historyEnabled, interests = settings.interests,
		discoveryEnabled = self.sync.ready, discoveryError = settings.error})
end

function Controller:saveDiscovery(settings, save)
	if not self.sync.ready then return end
	local _, refusal = save()
	settings.error = refusal
	self:renderSettings(true)
	self:refreshPages()
end

function Controller:newTab(source, query, background)
	local tab = Tab.new(self)
	ns.Scope.withScope(tab.scope, function()
		tab:attach(ns.Window(tab:configuration()))
		tab.navigation:updateAccount(accountProfile(self.account.user))
		if self.agreed then
			if query ~= nil then tab:show("search", {query = query}) else tab:show(self.manifest.startup) end
		end
	end)
	table.insert(self.tabs, tab)
	if source then source.window:addTabbedWindow(tab.window) end
	if not background and not _G.__headless then tab.window:show() end
	return tab
end

function Controller:closeTab(tab)
	tab:close()
	for index, candidate in ipairs(self.tabs) do
		if candidate == tab then
			table.remove(self.tabs, index)
			return
		end
	end
end

-- Plays `video` in `tab` (the active window when omitted), opened from the
-- list `queue`.
function Controller:play(video, tab, queue)
	(tab or self:activeTab()):play(video, queue)
end

function Controller:createWindow()
	local documents, version = self.services.documents, self.resources.accountAgreementVersion
	local tab = self:newTab()
	local function start()
		self.agreed = true
		self:installCommands()
		LocalLibrary({app = self.services}):prune()
		ns.Scope.withScope(tab.scope, function() tab:show(self.manifest.startup) end)
		self.backend:start(function() self:accountChanged() end)
	end
	-- No guest session or request to YouTube before the person agrees.
	if documents:accepted(version) then
		start()
	else
		tab.sheets:present("Agreement", {}, {
			cancel = function() tab.sheets:dismiss(); tab.window:close() end,
			confirm = function()
				documents:accept(version)
				tab.sheets:dismiss()
				start()
			end,
		})
	end
	return tab.window
end

-- Code enters the app through these methods: each runs with the app's store
-- bound (lua/data/model.lua). Callbacks that enter another way are wrapped
-- with Model.bound where they are made.
for name, method in pairs(Controller) do
	if type(method) == "function" and name ~= "new" then
		Controller[name] = function(self, ...)
			Model.bind(self.store)
			return method(self, ...)
		end
	end
end

return Controller
