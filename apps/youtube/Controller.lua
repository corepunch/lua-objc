local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")
local WebPage = require("ui.webpage")
local Model = require("data.model")
local Store = require("apps.youtube.Store")
local Tabs = require("apps.youtube.models.SearchTabs")
local Marks = require("apps.youtube.models.VideoMarks")
local History = require("apps.youtube.models.WatchHistory")
local Search = require("apps.youtube.pages.Search")
local Navigation = require("apps.youtube.controllers.Navigation")
local WatchDetails = require("apps.youtube.controllers.WatchDetails")
local App = require("data.app")
local Online = require("apps.youtube.services.Online")
local YouTube = require("apps.youtube.services.YouTube")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Library = require("apps.youtube.services.Library")

local APP = "apps/youtube/"
local VIEWS = APP .. "views/"
local SEARCH_LAYOUT = VIEWS .. "layouts/SearchWindow.etlua"

local Controller = {}
Controller.__index = Controller

function Controller.new(api, backend, library)
	library = library or Library.new(ns)
	local self = setmetatable({
		api = api or YouTube.configured(ns.http, ns.json_parse),
		library = library,
		store = Store(library:load(), library:loadHistory()),
		resources = xml.loadResources(APP .. "resources.xml"),
		tabs = {},
	}, Controller)
	backend = backend or App.backend({endpoint = "https://fra.cloud.appwrite.io/v1", project = "6b1aac3600236f2fda21", database = "video-browser"})
	self.online = Online.new(backend, ns.json_parse)
	self.account = backend.account
	self.subscriptions = Subscriptions.new(self.api, self.online)
	self.feedScope = ns.Scope.new()
	self.channels, self.ratings = {}, {}
	self.channelsReady, self.ratingsReady = false, false
	self.accountDraft = {email = "", password = ""}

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

function Controller:updateAccountRows()
	local user = self.account.user
	local profile = user and {name = user.anonymous and "Account" or user.email} or nil
	for _, tab in ipairs(self.tabs) do
		tab.navigation:updateAccount(profile)
		if tab.accountPage then self:renderAccount(tab) end
	end
end

function Controller:accountChanged()
	self.subscriptions:invalidate()
	self.channels, self.ratings = {}, {}
	self.channelsReady, self.ratingsReady = false, false
	self:updateAccountRows()
	if not self.account.user then return end
	local user = self.account.user
	self.online:list("subscriptions", function(rows, err)
		if self.account.user ~= user then return end
		self.channelsReady = rows ~= nil
		if err then self.accountError = err; self:updateAccountRows() end
		if rows then for _, row in ipairs(rows) do self.channels[row.channelId] = true end end
		for _, tab in ipairs(self.tabs) do if tab.player then self:renderVideoDetails(tab.player) end end
	end)
	self.online:list("video-ratings", function(rows, err)
		if self.account.user ~= user then return end
		self.ratingsReady = rows ~= nil
		if err then self.accountError = err; self:updateAccountRows() end
		if rows then for _, row in ipairs(rows) do self.ratings[row.videoId] = row.rating end end
		for _, tab in ipairs(self.tabs) do if tab.player and tab.watching then self:updateWatchToolbar(tab.player) end end
	end)
	for _, tab in ipairs(self.tabs) do
		if tab.page.destination == "subscriptions" then tab.page:cancel(); tab.page:browse("subscriptions") end
	end
end

function Controller:renderAccount(tab)
	if not tab.accountPage then return end
	tab.results:update({accountPage = true, user = self.account.user, emailDraft = self.accountDraft.email,
		busy = self.accountBusy == true, accountError = self.accountError, actions = tab.actions})
end

function Controller:accountAction(method)
	if self.accountBusy then return end
	local email, password = self.accountDraft.email, self.accountDraft.password
	if method ~= "signOut" and (not email:match("^[^@%s]+@[^@%s]+%.[^@%s]+$") or #password < 8) then
		self.accountError = "Enter an email and a password of at least eight characters."
		return self:updateAccountRows()
	end
	self.accountBusy, self.accountError = true, nil
	self.accountDraft.password = ""
	self:updateAccountRows()
	local function finished(user, err)
		self.accountBusy = false
		self.accountError = err and err.message or nil
		if user then self:accountChanged() else self:updateAccountRows() end
	end
	if method == "signOut" then
		self.account:signOut(function(ok, err)
			if not ok then return finished(nil, err) end
			self.account:anonymous(finished)
		end)
	else self.account[method](self.account, email, password, finished) end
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
		if tab.page.destination == "bookmarks" then tab.page:showLibrary(bookmarks, "bookmarks") end
	end
end

function Controller:watchToolbarData(player)
	Model.bind(self.store)
	local video = player.video
	return {resources = self.resources, actions = player.actions, watching = true,
		liked = self.ratings[video.id] == "like", disliked = self.ratings[video.id] == "dislike",
		shareURL = video and YouTube.watchURL(video.id) or ""}
end

function Controller:updateWatchToolbar(player)
	player.window.title, player.window.subtitle = player.video.title, player.video.channel or ""
	if player.toolbarScope then player.toolbarScope:dispose() end
	player.toolbarScope = ns.Scope.new()
	ns.Scope.withScope(player.toolbarScope, function()
		player.window:updateToolbar(xml.toolbarFile(SEARCH_LAYOUT, self:watchToolbarData(player), ns))
	end)
end

function Controller:sidebar(tab, navigate)
	tab.navigation = Navigation.new(xml, ns, function() return self.resources end, navigate, tab.actions.account)
	tab.navigation:updateAccount(self.account.user and {name = self.account.user.anonymous and "Account" or self.account.user.email} or nil)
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

function Controller:closeTab(tab)
	if tab.player then
		tab.player.details:close()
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

function Controller:newTab(source, query)
	query = query or ""
	Model.bind(self.store)
	local record = Tabs:open()
	local tab = {scope = ns.Scope.new()}
	tab.actions = {
		close = Model.bound(self.store, function() self:closeTab(tab) end),
		back = function() self:backFromVideo(tab) end,
		canGoBack = function() return tab.watching == true end,
		forward = function() self:forwardToVideo(tab) end,
		canGoForward = function() return tab.player ~= nil and not tab.watching end,
		account = function()
			self:backFromVideo(tab)
			tab.accountPage = true
			tab.searching = false
			tab.window:updateToolbar(tab.browseItems)
			tab.window.title = "Account"
			tab.navigation:select("account")
			self:renderAccount(tab)
		end,
		setEmail = function(value) self.accountDraft.email = value end,
		setPassword = function(value) self.accountDraft.password = value end,
		register = function() self:accountAction("register") end,
		signIn = function() self:accountAction("signIn") end,
		signOut = function() self:accountAction("signOut") end,
		retryAccount = function()
			self.accountBusy, self.accountError = true, nil
			self:updateAccountRows()
			self.online:start(function(user, err)
				self.accountBusy, self.accountError = false, err and err.message or nil
				self:accountChanged()
			end)
		end,
		subscriptions = function()

			self.subscriptions:invalidate()
			for _, other in ipairs(self.tabs) do
				if other ~= tab and other.page.feed == "subscriptions" then
					other.page:cancel()
					other.page:browse("subscriptions")
				end
			end
			tab.page:cancel()
			tab.page:browse("subscriptions")
		end,
		bookmarks = Model.bound(self.store, function()
			tab.page:showLibrary(Marks:bookmarks(), "bookmarks")
		end),
		history = Model.bound(self.store, function()
			tab.page:showLibrary(History:recent(), "history")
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
			tab.page:browse("home")
		end,
		search = function(command, field)
			if command ~= "submit" then return false end
			tab.page:submit(field.stringValue)
			return true
		end,
	}
	tab.actions.home = tab.actions.browse
	tab.actions.searchPage = function()
		self:backFromVideo(tab)
		if tab.accountPage then tab.accountPage = false; tab.page.render() end
		tab.page:openSearch()
		tab.window:focus(tab.searchField)
	end
	ns.Scope.withScope(tab.scope, function()
		local config, refs = xml.renderFile(SEARCH_LAYOUT, {resources = self.resources, actions = tab.actions}, ns)
		tab.pages, tab.watchHost = refs.pages, refs.watch
		config.sidebar = self:sidebar(tab, function(destination)
			self:backFromVideo(tab)
			tab.actions[destination == "search" and "searchPage" or destination]()
		end)
		tab.browseItems = config.toolbar
		local resources = function() return self.resources end
		tab.results = Template.new(refs.results, VIEWS .. "pages/Results.etlua", ns, resources)
		tab.page = Search.new(record, function(query, done, subscriptions, preview)
			done = Model.bound(self.store, done)
			if query ~= "" then return self.api:search(query, done) end
			if subscriptions then
				return ns.Scope.withScope(self.feedScope, function()
					return self.subscriptions:load(done, Model.bound(self.store, preview))
				end)
			end
			return self.api:popular(done)
		end, function()
			tab.accountPage = false
			local data = tab.page:data()
			data.actions.browse = tab.actions.browse
			data.actions.clearHistory = tab.actions.clearHistory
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
			if tab.searching ~= data.searching then
				tab.searching = data.searching
				tab.window:updateToolbar(tab.searching and tab.searchItems or tab.browseItems)
			end
			tab.navigation:select(tab.page.destination)
			tab.window.title = data.title
		end, function(row) self:play(row, tab) end)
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
	self.online:start(function(user, err)
		self.accountError = err and err.message or nil
		self:accountChanged()
	end)
	return tab.window
end

function Controller:backFromVideo(tab)
	if not tab.watching then return end
	tab.watching = false
	tab.pages:selectTab(0)
	local data = tab.page:data()
	tab.searching = data.searching
	tab.window:updateToolbar(tab.searching and tab.searchItems or tab.browseItems)
	tab.window.titleVisibility = 1
	tab.window.title, tab.window.subtitle = data.title, ""
	tab.navigation:select(tab.page.destination)
end

function Controller:forwardToVideo(tab)
	if not tab.player or tab.watching then return end
	tab.watching = true
	tab.pages:selectTab(1)
	tab.navigation:select("watch")
	tab.window.titleVisibility = 0
	self:updateWatchToolbar(tab.player)
end

function Controller:showPlayer(tab)
	local player = {scope = tab.scope, page = WebPage.new(), origin = tab, window = tab.window}
	player.actions = {
		back = tab.actions.back, canGoBack = tab.actions.canGoBack,
		forward = tab.actions.forward, canGoForward = tab.actions.canGoForward,
		hasVideo = function() return tab.watching == true end,
		canRate = function() return tab.watching == true and self.ratingsReady end,
		like = function() self:toggleMark(player, "liked") end,
		dislike = function() self:toggleMark(player, "disliked") end,
		bookmark = function() self:toggleMark(player, "bookmarked") end,
		subscribe = function()
			local channelId, user = player.video.channelId, self.account.user
			if not channelId or not user or not self.channelsReady or player.subscriptionBusy then return end
			local desired = not self.channels[channelId]
			player.subscriptionBusy = true
			self:renderVideoDetails(player)
			self.online:write("subscription", channelId, desired, function(ok, message)
				player.subscriptionBusy = false
				if self.account.user ~= user then return end
				if not ok then ns.Alert({title = "Could not save subscription", message = message, parent = player.window})
				else
					self.channels[channelId] = desired or nil
					self.subscriptions:invalidate()
					for _, open in ipairs(self.tabs) do
						if open.page.destination == "subscriptions" then
							open.page:cancel()
							open.page:browse("subscriptions")
						end
					end
				end
				self:renderVideoDetails(player)
			end)
		end,
		copyLink = function() ns.copyToClipboard(YouTube.watchURL(player.video.id)) end,
		browse = function()
			self:backFromVideo(tab)
			tab.actions.browse()
		end,
	}
	ns.Scope.withScope(tab.scope, function()
		player.content = Template.new(tab.watchHost, VIEWS .. "pages/Watch.etlua", ns)
		local _, refs = player.content:update({resources = self.resources, page = player.page, actions = player.actions})
		player.refs = refs
		local resources = function() return self.resources end
		player.footer = Template.new(refs.footer, VIEWS .. "pages/PlayerFooter.etlua", ns, resources)
		player.suggestions = Template.new(refs.suggestions, VIEWS .. "pages/Suggestions.etlua", ns, resources)
		local details = Template.new(refs.watchDetails, VIEWS .. "pages/WatchDetails.etlua", ns, resources)
		player.details = WatchDetails.new(self.api, details, player.scope, ns.Scope.withScope)
	end)
	player.page:observe(function(property, value)
		if property ~= "title" or tab.player ~= player then return end
		local errorMessage = value:match("^Error: (.+)")
		if errorMessage then self:renderVideoDetails(player, errorMessage) end
	end)
	tab.player = player
	return player
end

function Controller:renderVideoDetails(player, message)
	local video = player.video
	player.footer:update({title = video.title, channel = video.channel or "", channelId = video.channelId,
		channelURL = video.channelId and YouTube.channelURL(video.channelId) or nil,
		subscribed = video.channelId and self.channels[video.channelId] == true,
		subscriptionBusy = player.subscriptionBusy == true or not self.channelsReady, message = message, actions = player.actions})
end

function Controller:updateSuggestions(player)
	local tab = player.origin.page.tab
	local source = tab.rows
	if player.queueRows == source and player.queueVideo == player.video.id then return end
	player.queueRows, player.queueVideo = source, player.video.id
	local rows = tab:suggestions(player.video.id)
	local actions = {}
	for _, row in ipairs(rows) do
		actions["play-" .. row.id] = function() self:play(row, player.origin) end
	end
	player.suggestions:update({rows = rows, actions = actions})
end

function Controller:updateHistory(rows)
	if not self.library:saveHistory(rows) then return false end
	History:replace(rows)
	for _, tab in ipairs(self.tabs) do
		if tab.page.destination == "history" then tab.page:showLibrary(rows, "history") end
	end
	return true
end

function Controller:play(row, origin)
	local tab = origin or self:activeTab()
	local player = tab.player or self:showPlayer(tab)
	local changed = not player.video or player.video.id ~= row.id
	player.video = row
	if not tab.watching then
		self:forwardToVideo(tab)
	elseif changed then
		self:updateWatchToolbar(player)
	end
	self:updateSuggestions(player)
	if not changed then return end
	self:renderVideoDetails(player)
	local refs = player.refs
	refs.watchScroll:scrollTo("top")
	local autoplay = refs.watchScroll.contentSize.height > refs.web.frame.size.height / 2
	player.page:loadURL(YouTube.embed(row.id, autoplay))
	player.details:open(row.id)
	Model.bind(self.store)
	self:updateHistory(History:visited(row))
end

return Controller
