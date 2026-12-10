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
local Account = require("apps.youtube.controllers.Account")
local Navigation = require("apps.youtube.controllers.Navigation")
local Playback = require("apps.youtube.controllers.Playback")
local WatchDetails = require("apps.youtube.controllers.WatchDetails")
local GoogleAccount = require("apps.youtube.services.GoogleAccount")
local YouTube = require("apps.youtube.services.YouTube")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Library = require("apps.youtube.services.Library")

local APP = "apps/youtube/"
local VIEWS = APP .. "views/"
local WATCH_LAYOUT = VIEWS .. "layouts/VideoTab.etlua"
local SUGGESTION_LIMIT = 16

local Controller = {}
Controller.__index = Controller

function Controller.new(api, account, library)
	local key = os.getenv("YOUTUBE_API_KEY")
	if not api and (not key or key == "") then
		key = ns.Credentials.get("youtube.dataApiKey")
	end
	library = library or Library.new(ns)
	local self = setmetatable({
		api = api or YouTube.new(ns.http, ns.json_parse, key),
		library = library,
		store = Store(library:load(), library:loadHistory()),
		resources = xml.loadResources(APP .. "resources.xml"),
		tabs = {},
	}, Controller)
	account = account or GoogleAccount.new(ns, os.getenv("YOUTUBE_OAUTH_CLIENT_FILE"), function(token, done)
		return self.api:channel(token, done)
	end)
	self.subscriptions = Subscriptions.new(self.api, account)
	self.feedScope = ns.Scope.new()
	self.account = Account.new(ns, account, function()
		local active = self:activeTab()
		return active and active.window
	end, function() self:accountChanged() end)
	return self
end

function Controller:activeVideo()
	local player = self.player
	if player and player.video and player.window.keyWindow then return player end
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
			local mark = Marks:find(player.video.id)
			return true, mark and mark[name] == true or false
		end)
	end
	local commands = xml.renderFile(VIEWS .. "layouts/Commands.etlua", {actions = {
		newTab = function() self:newTab(self:activeVideo() or self:activeTab()) end,
		search = function()
			local active = self:activeVideo() or self:activeTab()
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
		pinPlaybackBar = videoAction("pinPlaybackBar"),
		playbackPinned = function()
			local player = self:activeVideo()
			return player ~= nil and not player.playback.standard, player ~= nil and player.playback.pinned == true
		end,
		standardControls = videoAction("standardControls"),
		youtubeControls = function()
			local player = self:activeVideo()
			return player ~= nil, player ~= nil and player.playback.standard == true
		end,
	}}, ns)
	ns.setCommands(commands)
end

function Controller:updateAccountRows()
	for _, tab in ipairs(self.tabs) do tab.navigation:updateAccount(self.account.profile) end
	if self.player then self.player.navigation:updateAccount(self.account.profile) end
end

function Controller:accountChanged()
	self.subscriptions:invalidate()
	self:updateAccountRows()
	for _, tab in ipairs(self.tabs) do
		if tab.page.tab.query == "" and not tab.page.library and not tab.page.searching then
			tab.page:cancel()
			tab.page:submit("", self.account:hasYouTubeAccess())
		end
	end
end

function Controller:toggleMark(player, flag)
	Model.bind(self.store)
	local mark = Marks:nextMark(player.video, flag)
	if not self.library:save(Marks:snapshot(mark)) then
		ns.Alert({title = "Could not save your video library", parent = player.window})
		return
	end
	Marks:apply(mark)
	if flag == "bookmarked" then
		local bookmarks = Marks:bookmarks()
		for _, tab in ipairs(self.tabs) do
			if tab.page.library == "bookmarks" then tab.page:showLibrary(bookmarks, "bookmarks") end
		end
	else
		self:updateWatchToolbar(player)
	end
end

function Controller:watchToolbarData(player)
	Model.bind(self.store)
	local video = player.video
	local mark = video and Marks:find(video.id)
	return {resources = self.resources, actions = player.actions,
		liked = mark and mark.liked or false, disliked = mark and mark.disliked or false,
		shareURL = video and YouTube.watchURL(video.id) or ""}
end

function Controller:updateWatchToolbar(player)
	if player.toolbarScope then player.toolbarScope:dispose() end
	player.toolbarScope = ns.Scope.new()
	ns.Scope.withScope(player.toolbarScope, function()
		player.window:updateToolbar(xml.toolbarFile(WATCH_LAYOUT, self:watchToolbarData(player), ns))
	end)
end

function Controller:sidebar(tab, navigate)
	tab.navigation = Navigation.new(xml, ns, function() return self.resources end, navigate, tab.actions.account)
	tab.navigation:updateAccount(self.account.profile)
	return tab.navigation.view
end

function Controller:activeTab()
	for _, tab in ipairs(self.tabs) do
		if tab.window.keyWindow then return tab end
	end
	for _, tab in ipairs(self.tabs) do
		if tab.window.visible then return tab end
	end
	return self.tabs[1] or self.player
end

function Controller:closeTab(tab)
	if self.player and self.player.origin == tab then self.player.origin = nil end
	tab.page:cancel()
	tab.page.tab:delete()
	tab.scope:dispose()
	for index, candidate in ipairs(self.tabs) do
		if candidate == tab then
			table.remove(self.tabs, index)
			if #self.tabs == 0 and not self.player then self.account:cancel() end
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
		unavailable = function() return false end,
		forward = function() self:forwardToVideo(tab) end,
		canGoForward = function() return self:canGoForward(tab) end,
		account = function() self.account:show(tab.window) end,
		subscriptions = function()
			if not self.account:hasYouTubeAccess() then return self.account:connect(tab.window) end
			tab.destination = "subscriptions"
			self.subscriptions:invalidate()
			for _, other in ipairs(self.tabs) do
				if other ~= tab and other.page.subscriptions then
					other.page:cancel()
					other.page:submit("", true)
				end
			end
			tab.page:cancel()
			tab.page:submit("", true)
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
			tab.destination = "home"
			tab.page:submit("", self.account:hasYouTubeAccess())
		end,
		search = function(command, field)
			if command ~= "submit" then return false end
			tab.page:submit(field.stringValue, false, true)
			return true
		end,
	}
	tab.actions.home = tab.actions.browse
	tab.actions.searchPage = function()
		tab.page:openSearch()
		tab.window:focus(tab.searchField)
	end
	ns.Scope.withScope(tab.scope, function()
		local config, refs = xml.renderFile(VIEWS .. "layouts/SearchWindow.etlua",
			{resources = self.resources, actions = tab.actions}, ns)
		config.sidebar = self:sidebar(tab, function(destination)
			tab.actions[destination == "search" and "searchPage" or destination]()
			if destination == "subscriptions" and not self.account:hasYouTubeAccess() then
				tab.navigation:select(tab.navigation.selected)
			end
		end)
		tab.refs = refs
		tab.searchField, tab.searchItems = refs.query, config.toolbar
		tab.browseItems = {}
		for _, item in ipairs(config.toolbar) do
			if item.id ~= "youtubeSearch" then table.insert(tab.browseItems, item) end
		end
		config.toolbar = tab.browseItems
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
			local data = tab.page:data()
			data.actions.browse = tab.actions.browse
			data.actions.clearHistory = tab.actions.clearHistory
			tab.results:update(data)
			if data.searching and (not tab.searching or tab.searchQuery ~= record.query) then
				if tab.searchField.stringValue ~= record.query then tab.searchField.stringValue = record.query end
			end
			tab.searchQuery = record.query
			if tab.searching ~= data.searching then
				tab.searching = data.searching
				tab.window:updateToolbar(tab.searching and tab.searchItems or tab.browseItems)
			end
			tab.navigation:select(tab.page.library or (data.searching and "search") or tab.destination or "home")
			tab.window.title = tab.page.library == "bookmarks" and "Bookmarks"
				or tab.page.library == "history" and "History"
				or tab.page.subscriptions and "Subscriptions"
				or (record.query ~= "" and record.query)
				or (data.searching and "Search" or "Video Browser")
		end, function(row) self:play(row, tab) end, "Popular on YouTube")
		tab.window = ns.Window(config)
		tab.page:submit(query, self.account:hasYouTubeAccess())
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
	self.account:restore()
	return tab.window
end

function Controller:backFromVideo()
	local player = self.player
	local tab = player.origin or self.tabs[1] or self:newTab(player)
	self:setPlayerOrigin(player, tab)
	if not _G.__headless then tab.window.tabGroup.selectedWindow = tab.window end
end

function Controller:setPlayerOrigin(player, origin)
	local previous = player.origin
	if previous == origin then return end
	player.origin = origin
	if previous then previous.window:validateToolbar() end
	origin.window:validateToolbar()
end

function Controller:canGoForward(tab)
	return self.player ~= nil and self.player.origin == tab
end

function Controller:forwardToVideo(tab)
	if self:canGoForward(tab) and not _G.__headless then
		self.player.window.tabGroup.selectedWindow = self.player.window
	end
end

function Controller:showPlayer(source)
	local player = {scope = ns.Scope.new(), page = WebPage.new(), origin = source}
	player.actions = {
		back = function() self:backFromVideo() end,
		unavailable = function() return false end,
		hasVideo = function() return player.video ~= nil end,
		account = function() self.account:show(player.window) end,
		like = function() self:toggleMark(player, "liked") end,
		dislike = function() self:toggleMark(player, "disliked") end,
		bookmark = function() self:toggleMark(player, "bookmarked") end,
		copyLink = function() ns.copyToClipboard(YouTube.watchURL(player.video.id)) end,
		playbackHover = function(inside) if player.playback then player.playback:hover(inside) end end,
		playPause = function() player.playback:toggle() end,
		seek = function(value) player.playback:seek(value) end,
		pinPlaybackBar = function() player.playback:togglePinned() end,
		standardControls = function() player.playback:toggleStandard() end,
		browse = function()
			self:backFromVideo()
			player.origin.actions.browse()
		end,
		searchPage = function()
			self:backFromVideo()
			player.origin.actions.searchPage()
		end,
		close = function()
			self.player = nil
			if player.origin then player.origin.window:validateToolbar() end
			if player.cancelDurations then player.cancelDurations() end
			player.playback:close()
			player.details:close()
			if player.toolbarScope then player.toolbarScope:dispose() end
			player.scope:dispose()
			if #self.tabs == 0 then self.account:cancel() end
		end,
	}
	ns.Scope.withScope(player.scope, function()
		local config, refs = xml.renderFile(WATCH_LAYOUT, self:watchToolbarData(player), ns)
		config.sidebar = self:sidebar(player, function(destination)
			self:backFromVideo()
			player.origin.actions[destination == "search" and "searchPage" or destination]()
			player.navigation:select("watch")
		end)
		player.refs = refs
		local resources = function() return self.resources end
		player.content = Template.new(refs.player, VIEWS .. "pages/Player.etlua", ns)
		player.footer = Template.new(refs.footer, VIEWS .. "pages/PlayerFooter.etlua", ns, resources)
		player.suggestions = Template.new(refs.suggestions, VIEWS .. "pages/Suggestions.etlua", ns, resources)
		local details = Template.new(refs.watchDetails, VIEWS .. "pages/WatchDetails.etlua", ns, resources)
		player.details = WatchDetails.new(self.api, details, player.scope, ns.Scope.withScope)
		player.content:update({page = player.page})
		player.window = ns.Window(config)
		player.playback = Playback.new(player.page, refs, ns.json_parse, ns._timerAfter,
			function() return player.window.keyWindow end,
			function()
				refs.watchScroll:scrollTo("top")
				return refs.watchScroll.contentSize.height > refs.player.frame.size.height / 2
			end)
	end)
	player.page:observe(function(property, value)
		if property ~= "title" or self.player ~= player then return end
		local errorMessage = value:match("^Error: (.+)")
		if errorMessage then self:renderVideoDetails(player, errorMessage) end
	end)
	self.player = player
	source.window:addTabbedWindow(player.window)
	source.window:validateToolbar()
	return player
end

function Controller:renderVideoDetails(player, message)
	local video = player.video
	player.footer:update({title = video.title, channel = video.channel or "",
		message = message, actions = player.actions})
end

function Controller:updateSuggestions(player, origin)
	if not origin then return end
	self:setPlayerOrigin(player, origin)
	local source = origin.page.tab.rows
	if player.queueRows == source and player.queueVideo == player.video.id then return end
	if player.cancelDurations then player.cancelDurations() end
	player.queueRows, player.queueVideo = source, player.video.id
	local rows, current = {}, player.video
	for _, row in ipairs(source) do
		if row.id ~= current.id then table.insert(rows, row) end
		if #rows == SUGGESTION_LIMIT then break end
	end
	local function render(durations)
		if self.player ~= player or player.queueRows ~= source or player.video ~= current then return end
		local cards, actions = {}, {
			previousSuggestions = function() player.suggestions.refs.shelf:scrollPage("back", true) end,
			nextSuggestions = function() player.suggestions.refs.shelf:scrollPage("forward", true) end,
		}
		for _, row in ipairs(rows) do
			table.insert(cards, {id = row.id, title = row.title, channel = row.channel,
				thumbnail = row.thumbnail, duration = durations[row.id] or row.duration})
			actions["play-" .. row.id] = function() self:play(row, player.origin) end
		end
		local width = #cards * tonumber(self.resources.suggestionWidth)
			+ math.max(#cards - 1, 0) * tonumber(self.resources.suggestionSpacing)
			+ 2 * tonumber(self.resources.pagePadding)
		player.suggestions:update({rows = cards, width = width, actions = actions})
	end
	render({})
	player.cancelDurations = nil
	if self.api.durations then
		player.cancelDurations = ns.Scope.withScope(player.scope, function()
			return self.api:durations(rows, render)
		end)
	end
end

function Controller:updateHistory(rows)
	if not self.library:saveHistory(rows) then return false end
	History:replace(rows)
	for _, tab in ipairs(self.tabs) do
		if tab.page.library == "history" then tab.page:showLibrary(rows, "history") end
	end
	return true
end

function Controller:play(row, origin)
	local player = self.player or self:showPlayer(origin or self:activeTab())
	if not _G.__headless then player.window.tabGroup.selectedWindow = player.window end
	if player.video and player.video.id == row.id then
		self:updateSuggestions(player, origin)
		return
	end
	player.video = row
	player.window.title = row.title
	self:updateWatchToolbar(player)
	self:renderVideoDetails(player)
	self:updateSuggestions(player, origin or player.origin)
	player.playback:open(row.id, nil, true)
	player.details:open(row.id)
	Model.bind(self.store)
	self:updateHistory(History:visited(row))
end

return Controller
