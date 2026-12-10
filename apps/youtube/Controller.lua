local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")
local WebPage = require("ui.webpage")
local Model = require("data.model")
local Store = require("apps.youtube.Store")
local Tabs = require("apps.youtube.models.SearchTabs")
local NavigationHistory = require("apps.youtube.models.NavigationHistory")
local Marks = require("apps.youtube.models.VideoMarks")
local History = require("apps.youtube.models.WatchHistory")
local Search = require("apps.youtube.pages.Search")
local Navigation = require("apps.youtube.controllers.Navigation")
local VideoFormat = require("apps.youtube.models.VideoFormat")
local WatchDetails = require("apps.youtube.controllers.WatchDetails")
local App = require("data.app")
local Online = require("apps.youtube.services.Online")
local YouTube = require("apps.youtube.services.YouTube")
local ChannelUploads = require("apps.youtube.services.ChannelUploads")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Library = require("apps.youtube.services.Library")
local Features = require("apps.youtube.controllers.Features")
local AccountPage = require("apps.youtube.controllers.AccountPage")
local Playlists = require("apps.youtube.models.Playlists")
local PlaylistItems = require("apps.youtube.models.PlaylistItems")

local APP = "apps/youtube/"
local VIEWS = APP .. "views/"
local SEARCH_LAYOUT = VIEWS .. "layouts/SearchWindow.etlua"

local Controller = {}
Controller.__index = Controller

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
	library = library or Library.new(ns)
	local self = setmetatable({
		api = api or YouTube.configured(ns.http, ns.json_parse),
		library = library,
		store = Store(library:load(), library:loadHistory()),
		resources = xml.loadResources(APP .. "resources.xml"),
		tabs = {},
	}, Controller)
	if not backend then
		local project = "6b1aac3600236f2fda21"
		backend = App.backend({endpoint = "https://fra.cloud.appwrite.io/v1", project = project,
			database = "video-browser", secrets = sessionStore(project)})
	end
	self.online = Online.new(backend, ns.json_parse)
	self.account = backend.account
	self.subscriptions = Subscriptions.new(self.api, self.online)
	self.feedScope = ns.Scope.new()
	self.channels, self.ratings = {}, {}
	self.channelsReady, self.ratingsReady = false, false
	self.accountPage = AccountPage.new(self.account, self.online, self.tabs,
		function() self:accountChanged() end, function() self:openSettings() end,
		function() self:openAccountPolicy() end, self.resources.accountAgreementVersion)
	self.features = Features.new({ns = ns, online = self.online, api = self.api, store = self.store, tabs = self.tabs, resources = self.resources,
		channels = function() return self.channels end,
		openSettings = function() self:openSettings() end,
		showChrome = function(tab, title, data) self:showFeatureChrome(tab, title, data) end,
		hideVideo = function(tab) self:hideVideo(tab) end,
		navigateFeature = function(tab, page, id, channel) self:navigateFeature(tab, page, id, channel) end,
		play = function(row, tab) self:play(row, tab) end,
		subscribe = function(tab, channel)
			if not self.channelsReady or tab.featureBusy then return end
			tab.featureBusy = true
			self.features:render(tab)
			self:setSubscription(tab, channel.id, not self.channels[channel.id], function(ok, message)
				tab.featureBusy, tab.featureError = false, message
				self.features:render(tab)
			end)
		end,
		topics = {{id = "news", name = self.resources.interestNews}, {id = "music", name = self.resources.interestMusic},
			{id = "gaming", name = self.resources.interestGaming}, {id = "education", name = self.resources.interestEducation},
			{id = "science", name = self.resources.interestScience}, {id = "film", name = self.resources.interestFilm}},
	})

	return self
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
	local function markState(name)
		return Model.bound(self.store, function()
			local player = self:activeVideo()
			if not player then return false, false end
			if name == "liked" or name == "disliked" then
				return self.ratingsReady, self.ratings[player.video.id] == (name == "liked" and "like" or "dislike")
			end
			local mark = Marks:find(player.video.id)
			return true, mark and mark[name] == true or false
		end)
	end
	local commands = xml.renderFile(VIEWS .. "layouts/Commands.etlua", {actions = {
		newTab = function() self:newTab(self:activeTab()) end,
		settings = function() self:openSettings() end,
		search = function()
			local active = self:activeTab()
			if active then active.actions.searchPage() end
		end,
		canSearch = function() return self:activeTab() ~= nil end,
		hasVideo = function() return self:activeVideo() ~= nil end,
		like = videoAction("like"),
		liked = markState("liked"),
		dislike = videoAction("dislike"),
		disliked = markState("disliked"),
		bookmark = videoAction("bookmark"),
		bookmarked = markState("bookmarked"),
		copyLink = videoAction("copyLink"),
	}}, ns)
	ns.setCommands(commands)
end

local function accountProfile(user)
	if not user then return nil end
	local name = not user.anonymous and user.name or nil
	return {name = name and name ~= "" and name or "Account"}
end

function Controller:updateAccountRows()
	local profile = accountProfile(self.account.user)
	for _, tab in ipairs(self.tabs) do
		tab.navigation:updateAccount(profile)
		self.accountPage:refresh(tab)
	end
	self:renderSettings()
end

function Controller:accountChanged()
	self.subscriptions:invalidate()
	self.channels, self.ratings = {}, {}
	self.channelsReady, self.ratingsReady = false, false
	self.store.subscriptions, self.store["video-ratings"] = {}, {}
	self.features:load(function()
		self:renderSettings(true)
		for _, tab in ipairs(self.tabs) do if tab.player then self:renderVideoDetails(tab.player) end end
	end)
	self:updateAccountRows()
	if not self.account.user then return end
	local user = self.account.user
	self.online:list("subscriptions", function(rows)
		if self.account.user ~= user then return end
		self.channelsReady = rows ~= nil
		if rows then self.store.subscriptions = rows end
		if rows then for _, row in ipairs(rows) do self.channels[row.channelId] = true end end
		self.features:refreshTabs()
		for _, tab in ipairs(self.tabs) do if tab.player then self:renderVideoDetails(tab.player) end end
	end)
	self.online:list("video-ratings", function(rows)
		if self.account.user ~= user then return end
		self.ratingsReady = rows ~= nil
		if rows then self.store["video-ratings"] = rows end
		if rows then for _, row in ipairs(rows) do self.ratings[row.videoId] = row.rating end end
		self.features:refreshTabs()
		for _, tab in ipairs(self.tabs) do if tab.player and tab.watching then self:updateWatchToolbar(tab.player) end end
	end)
	for _, tab in ipairs(self.tabs) do
		if tab.page.destination == "subscriptions" and not tab.featurePage and not tab.watching then
			tab.page:cancel(); tab.page:browse("subscriptions")
		end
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
			for _, topic in ipairs(self.features.options.topics) do
				if settings.interests[topic.name] then table.insert(selected, topic.name) end
			end
			self:saveDiscovery(settings, "preferences", {historyEnabled = settings.historyEnabled, interests = selected})
		end,
		resetDiscovery = function()
			if not self.features.ready or settings.busy then return end
			local response = ns.Alert({title = "Reset Discovery Preferences?", parent = settings.window,
				message = "Clears interests, dismissed videos and synced watch history. Subscriptions, ratings and playlists stay.",
				buttons = {"Cancel", "Reset"}})
			if response == 2 then self:saveDiscovery(settings, "reset-discovery") end
		end,
	}
	for _, topic in ipairs(self.features.options.topics) do
		settings.actions["interest-" .. topic.id] = function(value) settings.interests[topic.name] = value end
	end
	self.settings = settings
	ns.Scope.withScope(settings.scope, function()
		local config, refs = xml.renderFile(VIEWS .. "layouts/SettingsWindow.etlua",
			{resources = self.resources, actions = settings.actions}, ns)
		settings.window = ns.Window(config)
		settings.template = Template.new(refs.settingsBody, VIEWS .. "pages/Settings.etlua", ns, function() return self.resources end)
	end)
	self:renderSettings(true)
	if not _G.__headless then settings.window:show() end
	return settings.window
end

function Controller:renderSettings(refresh)
	local settings = self.settings
	if not settings or not settings.template then return end
	if refresh or settings.owner ~= self.account.user or not settings.interests then
		local pref = self.features:preferences()
		settings.owner, settings.historyEnabled, settings.interests = self.account.user, pref.historyEnabled, {}
		for _, topic in ipairs(pref.interests) do settings.interests[topic] = true end
	end
	settings.template:update({actions = settings.actions,
		topics = self.features.options.topics, historyEnabled = settings.historyEnabled, interests = settings.interests,
		discoveryEnabled = self.features.ready and not settings.busy, discoveryError = settings.error})
end

function Controller:saveDiscovery(settings, kind, value)
	if not self.features.ready or settings.busy then return end
	local user = self.account.user
	settings.busy, settings.error = true, nil
	self:renderSettings()
	self.online:write(kind, nil, value, function(ok, message)
		settings.busy = false
		if self.account.user ~= user then return end
		if not ok then
			settings.error = message
			return self:renderSettings()
		end
		self.features:load(function() self:renderSettings(true) end)
		self:renderSettings()
	end)
end

function Controller:toggleMark(player, flag)
	if flag ~= "bookmarked" then
		if not self.ratingsReady then return end
		local desired = flag == "liked" and "like" or "dislike"
		if self.ratings[player.video.id] == desired then desired = nil end
		local user, videoId = self.account.user, player.video.id
		return self.online:write("rating", videoId, desired, function(ok, message)
			if self.account.user ~= user then return end
			if not ok then return ns.Alert({title = "Could not save rating", message = message, parent = player.window}) end
			self.ratings[videoId] = desired
			local rows = {}
			for id, rating in pairs(self.ratings) do table.insert(rows, {id = id, videoId = id, rating = rating}) end
			self.store["video-ratings"] = rows
			self.features:refreshTabs()
			for _, tab in ipairs(self.tabs) do if tab.player and tab.watching and tab.player.video.id == videoId then self:updateWatchToolbar(tab.player) end end
		end)
	end
	Model.bind(self.store)
	local mark = Marks:nextMark(player.video)
	if not self.library:save(Marks:snapshot(mark)) then
		ns.Alert({title = "Could not save your video library", parent = player.window})
		return
	end
	Marks:apply(mark)
	local bookmarks = Marks:bookmarks()
	for _, tab in ipairs(self.tabs) do
		if tab.page.destination == "bookmarks" and not tab.featurePage then
			tab.page:showCollection(bookmarks, "bookmarks")
		end
	end
end

function Controller:watchToolbarData(player)
	Model.bind(self.store)
	local video = player.video
	local later = Playlists:find({kind = "watchLater"})
	local saved = later and PlaylistItems:find({playlistId = later.id, videoId = video.id}) ~= nil
	local actions, savePlaylists = {}, {}
	for name, callback in pairs(player.actions) do actions[name] = callback end
	for _, playlist in ipairs(Playlists:select({kind = "playlist"}, {order = "name asc"})) do
		local itemSaved = PlaylistItems:find({playlistId = playlist.id, videoId = video.id}) ~= nil
		table.insert(savePlaylists, {id = playlist.id, name = playlist.name, saved = itemSaved})
		actions["save-to-" .. playlist.id] = function() self:saveVideo(player, playlist, video.id) end
	end
	return {resources = self.resources, actions = actions, watching = true, watchData = {
		liked = self.ratings[video.id] == "like", disliked = self.ratings[video.id] == "dislike",
		shareURL = YouTube.watchURL(video.id), channelId = video.channelId,
		subscribed = video.channelId and self.channels[video.channelId] == true,
		watchLaterSaved = saved, savePlaylists = savePlaylists,
		libraryBusy = player.libraryBusy == true or not self.features.ready,
	}}
end

function Controller:updateWatchToolbar(player)
	if not player.origin.watching or not player.video then return end
	player.window.title, player.window.subtitle = player.video.title, player.video.channel or ""
	player.window.titleVisibility = 0
	if player.toolbarScope then player.toolbarScope:dispose() end
	player.toolbarScope = ns.Scope.new()
	ns.Scope.withScope(player.toolbarScope, function()
		player.window:updateToolbar(xml.toolbarFile(SEARCH_LAYOUT, self:watchToolbarData(player), ns))
	end)
end

function Controller:showFeatureChrome(tab, title, data)
	if tab.featureToolbarScope then tab.featureToolbarScope:dispose() end
	tab.featureToolbarScope = ns.Scope.new()
	local actions = setmetatable({
		canSubscribeChannel = function() return self.channelsReady and not tab.featureBusy end,
		canEditLibrary = function() return self.features.ready and not tab.featureBusy end,
	}, {__index = function(_, key) return data.actions[key] or tab.actions[key] end})
	ns.Scope.withScope(tab.featureToolbarScope, function()
		tab.window:updateToolbar(xml.toolbarFile(SEARCH_LAYOUT, {
			resources = self.resources, actions = actions, featureChrome = {
				featurePage = data.featurePage, subscribed = data.subscribed,
				channelURL = data.channel and YouTube.channelURL(data.channel.id) or nil,
				hasPlaylist = data.playlist ~= nil, hasGroup = data.hasGroup,
			},
		}, ns))
	end)
	tab.browseChromeKey = nil
	tab.window.title, tab.window.subtitle, tab.window.titleVisibility = title, "", 0
end

function Controller:showBrowseChrome(tab, data, force)
	if tab.featureToolbarScope then tab.featureToolbarScope:dispose(); tab.featureToolbarScope = nil end
	local key = data.searching and "search" or data.history and "history" or data.categoryPage and "category" or "browse"
	if key == "history" and not tab.historyItems then
		tab.historyItems = ns.Scope.withScope(tab.scope, xml.toolbarFile, SEARCH_LAYOUT,
			{resources = self.resources, actions = tab.actions, history = true}, ns)
	end
	if force or tab.browseChromeKey ~= key then
		local items = data.searching and tab.searchItems or data.history and tab.historyItems or tab.browseItems
		tab.window:updateToolbar(items)
	end
	tab.browseChromeKey, tab.searching = key, data.searching
	tab.window.title, tab.window.subtitle, tab.window.titleVisibility = data.title, "", 0
	tab.navigation:select(data.categoryPage and "home" or data.shortsGrid and "shorts" or tab.page.destination)
	tab.window:validateToolbar()
end

function Controller:sidebar(tab, navigate)
	tab.navigation = Navigation.new(xml, ns, function() return self.resources end, navigate, tab.actions.account)
	tab.navigation:updateAccount(accountProfile(self.account.user))
	return tab.navigation.view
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

local function browseHistoryKey(page)
	if not page.destination then return nil end
	local suffix = (page.destination == "category" or page.destination == "suggested" or page.destination == "shortsGrid") and (":" .. page.route)
		or page.destination == "search" and (":" .. page.tab.query) or ""
	return "browse:" .. page.destination .. suffix
end

local function featureHistoryKey(page, id)
	return "feature:" .. page .. ":" .. (id or "")
end

function Controller:historyEntry(tab)
	if tab.watching and tab.player and tab.player.video then
		local player = tab.player
		return {kind = "video", key = "video:" .. player.video.id,
			video = player.video, queue = player.queueRows or tab.page.tab.rows}
	elseif tab.featurePage then
		return {kind = "feature", key = featureHistoryKey(tab.featurePage, tab.featureId),
			page = tab.featurePage, id = tab.featureId, channel = tab.featurePage == "channel" and tab.featureChannel or nil}
	elseif tab.page and tab.page.destination then
		return {kind = "browse", key = browseHistoryKey(tab.page), snapshot = tab.page:snapshot()}
	end
end

function Controller:beginNavigation(tab, key)
	local current = self:historyEntry(tab)
	if current and current.key ~= key then
		tab.historyStack:record(current)
		tab.accountForm = nil
	end
	self:hideVideo(tab)
end

function Controller:navigateFeature(tab, page, id, channel)
	self:beginNavigation(tab, featureHistoryKey(page, id))
	self.features:show(tab, page, id, channel)
end

function Controller:moveHistory(tab, direction)
	if not tab.historyStack:canMove(direction) then return end
	local entry = tab.historyStack:move(direction, self:historyEntry(tab))
	if not entry then return end
	tab.accountForm = nil
	if entry.kind == "video" then
		self.features:cancel(tab)
		tab.page:cancel()
		self:displayVideo(entry.video, tab, entry.queue, true)
	elseif entry.kind == "feature" then
		self:hideVideo(tab)
		self.features:show(tab, entry.page, entry.id, entry.channel)
	else
		self:hideVideo(tab)
		local destination = entry.snapshot.destination
		Model.bind(self.store)
		if destination == "history" or destination == "bookmarks" then
			tab.page:showCollection(destination == "history" and History:recent() or Marks:bookmarks(), destination)
		else
			tab.page:restore(entry.snapshot)
		end
	end
	tab.window:validateToolbar()
end

function Controller:closeTab(tab)
	tab.accountForm = nil
	tab.historyStack = NavigationHistory.new()
	self.features:cancel(tab)
	if tab.featureToolbarScope then tab.featureToolbarScope:dispose() end
	if tab.player then
		tab.player.details:close()
		if tab.player.cancelChannelUploads then tab.player.cancelChannelUploads() end
		if tab.player.toolbarScope then tab.player.toolbarScope:dispose() end
		tab.player = nil
	end
	tab.page:cancel()
	tab.page.tab:delete()
	tab.scope:dispose()
	for index, candidate in ipairs(self.tabs) do
		if candidate == tab then
			table.remove(self.tabs, index)
			return
		end
	end
end

function Controller:loadShorts(done)
	local feed = self.shortFeed
	if feed and os.time() < feed.expires then return done(feed.rows) end
	return self.api:shorts(function(rows, message)
		if rows then self.shortFeed = {rows = rows, expires = os.time() + 600} end
		done(rows, message)
	end)
end

function Controller:newTab(source, query)
	query = query or ""
	Model.bind(self.store)
	local record = Tabs:open()
	local tab = {scope = ns.Scope.new(), historyStack = NavigationHistory.new()}
	tab.actions = {
		close = Model.bound(self.store, function() self:closeTab(tab) end),
		back = function()
			if self.accountPage:isVisible(tab) and tab.accountForm and tab.accountForm.mode == "register" then
				self.accountPage:backFromRegistration(tab)
			else self:moveHistory(tab, "back") end
		end,
		canGoBack = function()
			if self.accountPage:isVisible(tab) and tab.accountForm and tab.accountForm.mode == "register" then
				return not self.accountPage.busy
			end
			return tab.historyStack:canMove("back")
		end,
		forward = function() self:moveHistory(tab, "forward") end,
		canGoForward = function() return tab.historyStack:canMove("forward") end,
		account = function()
			if self.accountPage:isVisible(tab) then return end
			self:beginNavigation(tab, "browse:account")
			tab.page:showCollection({}, "account")
			local email = tab.results.refs.accountEmail
			if email then tab.window:focus(email) end
		end,
		subscriptions = function()
			self:beginNavigation(tab, "browse:subscriptions")
			self.subscriptions:invalidate()
			for _, other in ipairs(self.tabs) do
				if other ~= tab and other.page.feed == "subscriptions" and not other.featurePage and not other.watching then
					other.page:cancel()
					other.page:browse("subscriptions")
				end
			end
			tab.page:cancel()
			tab.page:browse("subscriptions")
		end,
		bookmarks = Model.bound(self.store, function()
			self:beginNavigation(tab, "browse:bookmarks")
			tab.page:showCollection(Marks:bookmarks(), "bookmarks")
		end),
		history = Model.bound(self.store, function()
			self:beginNavigation(tab, "browse:history")
			tab.page:showCollection(History:recent(), "history")
		end),
		clearHistory = Model.bound(self.store, function()
			local response = ns.Alert({title = "Clear Watch History?", parent = tab.window,
				message = "This clears Video Browser’s local history on this Mac. Your YouTube history is managed in YouTube.",
				buttons = {"Cancel", "Clear History"}})
			if response == 2 and not self:updateHistory({}) then
				ns.Alert({title = "Could not clear watch history", parent = tab.window})
			end
		end),
		browse = function()
			self:beginNavigation(tab, "browse:home")
			tab.page:browse("home")
		end,
		search = function(command, field)
			if command ~= "submit" then return false end
			tab.page:submit(field.stringValue)
			return true
		end,
	}
	tab.actions.home = tab.actions.browse
	tab.actions.shorts = function() tab.page:openShorts() end
	for _, destination in ipairs({"forYou", "watchLater", "playlists", "channels"}) do
		tab.actions[destination] = function() self:navigateFeature(tab, destination) end
	end
	tab.actions.searchPage = function()
		if tab.featurePage or tab.page.destination ~= "search" then
			tab.page:submit("")
		else
			self:beginNavigation(tab, browseHistoryKey(tab.page))
			tab.page.render()
		end
		tab.window:focus(tab.searchField)
	end
	ns.Scope.withScope(tab.scope, function()
		local config, refs = xml.renderFile(SEARCH_LAYOUT, {resources = self.resources, actions = tab.actions}, ns)
		tab.pages, tab.watchHost = refs.pages, refs.watch
		config.sidebar = self:sidebar(tab, function(destination)
			tab.actions[destination == "search" and "searchPage" or destination]()
		end)
		tab.browseItems = config.toolbar
		local resources = function() return self.resources end
		tab.results = Template.new(refs.results, VIEWS .. "pages/Results.etlua", ns, resources)
		tab.page = Search.new(record, function(query, done, subscriptions, preview, feed)
			done = Model.bound(self.store, done)
			if feed == "shorts" then return self:loadShorts(done) end
			if query ~= "" then return self.api:search(query, done) end
			if subscriptions then
				return ns.Scope.withScope(self.feedScope, function()
					return self.subscriptions:load(done, Model.bound(self.store, preview))
				end)
			end
			return self.api:popular(done)
		end, function()
			self.features:cancel(tab)
			tab.featurePage = nil
			local data = tab.page:data()
			data.actions.browse = tab.actions.browse
			data.actions.clearHistory = tab.actions.clearHistory
			if data.account then
				data.accountData = self.accountPage:data(tab)
				data.actions = data.accountData.actions
			else tab.accountForm = nil end
			tab.results:update(data)
			if data.searching and not tab.searchItems then
				local items, searchRefs = ns.Scope.withScope(tab.scope, xml.toolbarFile, SEARCH_LAYOUT,
					{resources = self.resources, actions = tab.actions, searching = true}, ns)
				tab.searchItems, tab.searchField = items, searchRefs.query
			end
			if data.searching and tab.searchQuery ~= data.query then
				tab.searchField.stringValue = data.query
			end
			tab.searchQuery = data.searching and data.query or nil
			if tab.watching then return end
			self:showBrowseChrome(tab, data)
		end, function(row) self:play(row, tab) end, function(category, done)
			return self.api:popularCategory(category, Model.bound(self.store, done))
		end, function(key) self:beginNavigation(tab, key) end)
		tab.window = ns.Window(config)
		if query ~= "" then tab.page:submit(query) else tab.actions.browse() end
	end)
	table.insert(self.tabs, tab)
	if source then source.window:addTabbedWindow(tab.window) end
	if not _G.__headless then tab.window:show() end
	return tab
end

function Controller:createWindow()
	self:installCommands()
	Model.bind(self.store)
	if History:needsPruning() then self:updateHistory(History:recent()) end
	local tab = self:newTab()
	self.online:start(function()
		self:accountChanged()
	end)
	return tab.window
end

function Controller:hideVideo(tab)
	if not tab.watching then return end
	tab.watching = false
	tab.pages:selectTab(0)
end

function Controller:backFromVideo(tab)
	if tab.watching then self:moveHistory(tab, "back") end
end

function Controller:showVideoPage(tab)
	tab.watching = true
	tab.browseChromeKey = nil
	tab.pages:selectTab(1)
	tab.navigation:select("watch")
	self:updateWatchToolbar(tab.player)
end

function Controller:setSubscription(tab, channelId, desired, done)
	local user = self.account.user
	self.online:write("subscription", channelId, desired, function(ok, message)
		if self.account.user ~= user then return end
		if ok then
			self.channels[channelId] = desired or nil
			local rows = {}
			for id in pairs(self.channels) do table.insert(rows, {id = id, channelId = id}) end
			self.store.subscriptions = rows
			self.subscriptions:invalidate()
			for _, open in ipairs(self.tabs) do
				if open.page.destination == "subscriptions" and not open.featurePage and not open.watching then
					open.page:cancel()
					open.page:browse("subscriptions")
				end
			end
		end
		done(ok, message)
		if ok then self.features:load() end
		for _, open in ipairs(self.tabs) do if open.player then self:renderVideoDetails(open.player) end end
	end)
end

function Controller:saveVideo(player, playlist, videoID)
	Model.bind(self.store)
	if not self.features.ready or player.libraryBusy then return end
	local videoId, user = videoID or player.video.id, self.account.user
	local watchLater = not playlist
	local later = Playlists:find({kind = "watchLater"})
	local saved = later and PlaylistItems:find({playlistId = later.id, videoId = videoId}) ~= nil
	player.libraryBusy = true
	self:renderVideoDetails(player)
	local value = {playlistId = playlist and playlist.id, add = not playlist or not PlaylistItems:find({playlistId = playlist.id, videoId = videoId})}
	if watchLater then value = not saved end
	self.online:write(watchLater and "watch-later" or "playlist-item", videoId,
		value, function(ok, message)
			player.libraryBusy = false
			if self.account.user ~= user then return end
			if not ok then ns.Alert({title = "Could not save video", message = message, parent = player.window})
			else self.features:load(function()
				for _, open in ipairs(self.tabs) do if open.player then self:renderVideoDetails(open.player) end end
			end) end
			self:renderVideoDetails(player)
		end)
end

function Controller:showPlayer(tab, short)
	local player = {scope = tab.scope, page = WebPage.new(), origin = tab, window = tab.window}
	player.actions = {
		back = tab.actions.back, canGoBack = tab.actions.canGoBack,
		forward = tab.actions.forward, canGoForward = tab.actions.canGoForward,
		hasVideo = function() return tab.watching == true end,
		canRate = function() return tab.watching == true and self.ratingsReady end,
		like = function() self:toggleMark(player, "liked") end,
		dislike = function() self:toggleMark(player, "disliked") end,
		bookmark = function() self:toggleMark(player, "bookmarked") end,
		watchLater = function() self:saveVideo(player) end,
		newVideoPlaylist = function() self:newVideoPlaylist(player) end,
		canSubscribe = function() return self.channelsReady and not player.subscriptionBusy end,
		channel = function()
			self:navigateFeature(tab, "channel", player.video.channelId, {id = player.video.channelId, title = player.video.channel})
		end,
		subscribe = function()
			local channelId, user = player.video.channelId, self.account.user
			if not channelId or not user or not self.channelsReady or player.subscriptionBusy then return end
			local desired = not self.channels[channelId]
			player.subscriptionBusy = true
			self:renderVideoDetails(player)
			self:setSubscription(tab, channelId, desired, function(ok, message)
				player.subscriptionBusy = false
				if self.account.user ~= user then return end
				if not ok then ns.Alert({title = "Could not save subscription", message = message, parent = player.window})
				end
				self:renderVideoDetails(player)
			end)
		end,
		copyLink = function() ns.copyToClipboard(YouTube.watchURL(player.video.id)) end,
		browse = tab.actions.browse,
	}
	ns.Scope.withScope(tab.scope, function()
		player.content = Template.new(tab.watchHost, VIEWS .. "pages/Watch.etlua", ns)
		local _, refs = player.content:update({resources = self.resources, page = player.page, short = short, actions = player.actions})
		player.refs, player.short = refs, short
		local resources = function() return self.resources end
		player.footer = Template.new(refs.footer, VIEWS .. "pages/PlayerFooter.etlua", ns, resources)
		player.suggestions = Template.new(refs.suggestions, VIEWS .. "sections/WatchShelf.etlua", ns, resources)
		player.channelShelf = Template.new(refs.moreFromChannel, VIEWS .. "sections/WatchShelf.etlua", ns, resources)
		player.shortNavigation = Template.new(refs.shortNavigation, VIEWS .. "sections/ShortNavigation.etlua", ns, resources)
		local details = Template.new(refs.watchDetails, VIEWS .. "pages/WatchDetails.etlua", ns, resources)
		player.details = WatchDetails.new(self.api, details, player.scope, ns.Scope.withScope, function(id, title)
			self:navigateFeature(tab, "channel", id, {id = id, title = title})
		end)
	end)
	player.page:observe(function(property, value)
		if property ~= "title" or tab.player ~= player then return end
		local errorMessage = value:match("^Error: (.+)")
		if errorMessage then self:renderVideoDetails(player, errorMessage) end
	end)
	tab.player = player
	return player
end

function Controller:newVideoPlaylist(player)
	if not self.features.ready or player.libraryBusy then return end
	local videoId, user = player.video.id, self.account.user
	self.features:editName(player.origin, "New Playlist", "", "Create", function(name)
		if self.account.user ~= user then return end
		player.libraryBusy = true
		self:renderVideoDetails(player)
		self.online:write("playlist", nil, {name = name}, function(ok, message, result)
			if self.account.user ~= user then player.libraryBusy = false; return end
			if not ok then
				player.libraryBusy = false
				self:renderVideoDetails(player)
				return ns.Alert({title = "Could not create playlist", message = message, parent = player.window})
			end
			player.libraryBusy = false
			self:saveVideo(player, {id = result.id}, videoId)
		end)
	end)
end

function Controller:renderVideoDetails(player, message)
	if not player.video then return end
	if message then
		player.refs.footer.hidden = false
		player.footer:update({message = message})
		return
	end
	self:updateWatchToolbar(player)
end

local function renderWatchShelf(host, template, section, browse, play)
	host.hidden = #section.videos == 0
	if host.hidden then return end
	local actions = {["category-" .. section.slug] = browse}
	for _, row in ipairs(section.videos) do actions["play-" .. row.id] = function() play(row) end end
	template:update({section = section, actions = actions})
	template.refs.shelf1:scrollTo("top", false)
end

function Controller:updateSuggestions(player, source)
	local origin = player.origin
	local tab = origin.page.tab
	source = source or tab.rows
	local id = player.video.id
	if player.queueRows == source and player.queueVideo == id then return end
	player.queueRows, player.queueVideo = source, id
	local rows = tab:suggestions(id, source)
	local route = "/suggested/" .. id
	renderWatchShelf(player.refs.suggestions, player.suggestions,
		{title = "Suggested", slug = "suggested", videos = rows}, function()
		self:beginNavigation(origin, "browse:suggested:" .. route)
		origin.page:showCollection(rows, "suggested", route)
	end, function(row) self:play(row, origin, source) end)
end

function Controller:updateShortNavigation(player, source)
	local rows, index = {}, nil
	for _, row in ipairs(source) do
		if row.isShort then
			table.insert(rows, row)
			if row.id == player.video.id then index = #rows end
		end
	end
	player.refs.shortNavigation.hidden = not index or #rows < 2
	if player.refs.shortNavigation.hidden then return end
	local function neighbor(offset)
		local row = rows[index + offset]
		if row then self:play(row, player.origin, source) end
	end
	player.shortNavigation:update({index = index, count = #rows,
		hasPrevious = index > 1, hasNext = index < #rows,
		actions = {previous = function() neighbor(-1) end, next = function() neighbor(1) end}})
end

function Controller:updateChannelShelf(player)
	if player.cancelChannelUploads then player.cancelChannelUploads() end
	player.refs.moreFromChannel.hidden = true
	local origin, video = player.origin, player.video
	if player.short or not video.channelId or video.channelId == "" then return end
	player.cancelChannelUploads = ns.Scope.withScope(player.scope, ChannelUploads.load, self.api, video.channelId,
		function(uploads, _, channel)
			if not uploads or not channel then return end
			local rows, seen = {}, {[video.id] = true}
			for _, row in ipairs(VideoFormat.regular(uploads)) do
				if not seen[row.id] then
					seen[row.id] = true
					table.insert(rows, row)
				end
			end
			renderWatchShelf(player.refs.moreFromChannel, player.channelShelf,
				{title = "More From " .. channel.title, slug = "channel", videos = rows,
					accessibilityLabel = "See all videos from " .. channel.title},
				function() self:navigateFeature(origin, "channel", channel.id, channel) end,
				function(row) self:play(row, origin, rows) end)
		end)
end

function Controller:updateHistory(rows)
	if not self.library:saveHistory(rows) then return false end
	History:replace(rows)
	for _, tab in ipairs(self.tabs) do
		if tab.page.destination == "history" and not tab.featurePage then
			tab.page:showCollection(rows, "history")
		end
	end
	return true
end

function Controller:play(row, origin, queue)
	local tab = origin or self:activeTab()
	local current = self:historyEntry(tab)
	if current and current.key ~= "video:" .. row.id then
		tab.historyStack:record(current)
		tab.accountForm = nil
		tab.page:cancel()
		self.features:cancel(tab)
	end
	self:displayVideo(row, tab, queue)
end

function Controller:displayVideo(row, tab, queue, restoring)
	local short = row.isShort == true
	local player = tab.player or self:showPlayer(tab, short)
	if player.short ~= short then
		local _, refs = player.content:update({
			resources = self.resources, page = player.page, short = short, actions = player.actions})
		player.refs, player.short = refs, short
	end
	local changed = not player.video or player.video.id ~= row.id
	player.video = row
	if not tab.watching then self:showVideoPage(tab)
	elseif changed then self:updateWatchToolbar(player) end
	local source = queue or tab.page.tab.rows
	if short then
		player.queueRows, player.queueVideo = source, nil
		player.refs.suggestions.hidden = true
		self:updateShortNavigation(player, source)
	else
		player.refs.shortNavigation.hidden = true
		self:updateSuggestions(player, source)
	end
	if not changed then return end
	player.refs.footer.hidden = true
	player.footer:update({})
	local refs = player.refs
	refs.watchScroll:scrollTo("top")
	local autoplay = refs.watchScroll.contentSize.height > refs.web.frame.size.height / 2
	player.page:loadURL(YouTube.embed(row.id, autoplay))
	player.details:open(row.id)
	self:updateChannelShelf(player)
	if not restoring then
		Model.bind(self.store)
		self:updateHistory(History:visited(row))
		self.features:saveHistory(row)
	end
end

return Controller
