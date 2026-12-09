local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")
local WebPage = require("ui.webpage")
local Model = require("data.model")
local Store = require("apps.youtube.Store")
local Tabs = require("apps.youtube.models.SearchTabs")
local Marks = require("apps.youtube.models.VideoMarks")
local Search = require("apps.youtube.pages.Search")
local Account = require("apps.youtube.controllers.Account")
local GoogleAccount = require("apps.youtube.services.GoogleAccount")
local YouTube = require("apps.youtube.services.YouTube")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Library = require("apps.youtube.services.Library")

local APP = "apps/youtube/"
local VIEWS = APP .. "views/"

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
		store = Store(library:load()),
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

function Controller:toolbarData(tab)
	Model.bind(self.store)
	local mark = tab.video and Marks:find(tab.video.id)
	return {resources = self.resources, actions = tab.actions, profile = self.account.profile or false,
		liked = mark and mark.liked or false, bookmarked = mark and mark.bookmarked or false}
end

function Controller:updateToolbar(tab)
	if tab.toolbarScope then tab.toolbarScope:dispose() end
	tab.toolbarScope = ns.Scope.new()
	ns.Scope.withScope(tab.toolbarScope, function()
		tab.window:updateToolbar(xml.toolbarFile(tab.layout, self:toolbarData(tab), ns))
	end)
end

function Controller:updateAccountToolbars()
	for _, tab in ipairs(self.tabs) do self:updateToolbar(tab) end
	if self.player then self:updateToolbar(self.player) end
end

function Controller:accountChanged()
	self.subscriptions:invalidate()
	self:updateAccountToolbars()
	for _, tab in ipairs(self.tabs) do
		if tab.page.tab.query == "" and not tab.page.bookmarks then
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
	self:updateToolbar(player)
	if flag == "bookmarked" then
		local bookmarks = Marks:bookmarks()
		for _, tab in ipairs(self.tabs) do
			if tab.page.bookmarks then tab.page:showBookmarks(bookmarks) end
		end
	end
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
	if tab.toolbarScope then tab.toolbarScope:dispose() end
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
	local tab = {scope = ns.Scope.new(), layout = VIEWS .. "layouts/SearchWindow.etlua"}
	tab.actions = {
		close = Model.bound(self.store, function() self:closeTab(tab) end),
		navigationUnavailable = function() return false end,
		forward = function() self:forwardToVideo(tab) end,
		canGoForward = function() return self:canGoForward(tab) end,
		newTabFromMenu = function() self:newTab(self:activeTab()) end,
		newTab = function() self:newTab(tab) end,
		account = function() self.account:show(tab.window) end,
		subscriptions = function()
			if not self.account:hasYouTubeAccess() then return self.account:connect(tab.window) end
			self.subscriptions:invalidate()
			for _, other in ipairs(self.tabs) do
				if other ~= tab and other.page.subscriptions then
					other.page:cancel()
					other.page:submit("", true)
				end
			end
			tab.page:cancel()
			tab.actions.browse()
		end,
		bookmarks = Model.bound(self.store, function()
			tab.refs.query.stringValue = ""
			tab.page:showBookmarks(Marks:bookmarks())
		end),
		browse = function()
			tab.refs.query.stringValue = ""
			tab.page:submit("", self.account:hasYouTubeAccess())
		end,
		search = function(command, field)
			if command ~= "submit" then return false end
			tab.page:submit(field.stringValue, self.account:hasYouTubeAccess())
			return true
		end,
	}
	ns.Scope.withScope(tab.scope, function()
		local data = self:toolbarData(tab)
		data.primary = #self.tabs == 0
		local config, refs = xml.renderFile(tab.layout, data, ns)
		tab.refs = refs
		tab.results = Template.new(refs.results, VIEWS .. "pages/Results.etlua", ns, function() return self.resources end)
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
			tab.results:update(data)
			tab.window.title = tab.page.bookmarks and "Bookmarks"
				or tab.page.subscriptions and "Subscriptions"
				or (record.query == "" and "Video Browser" or record.query)
		end, function(row) self:play(row, tab) end, "Popular on YouTube")
		tab.window = ns.Window(config)
		tab.window:validateToolbar()
		tab.refs.query.stringValue = query
		tab.page:submit(query, self.account:hasYouTubeAccess())
	end)
	table.insert(self.tabs, tab)
	if source then source.window:addTabbedWindow(tab.window) end
	if not _G.__headless then tab.window:show() end
	return tab
end

function Controller:createWindow()
	local tab = self:newTab()
	self.account:restore()
	return tab.window
end

function Controller:backFromVideo()
	local player = self.player
	local tab = player.origin or self.tabs[1] or self:newTab(player)
	player.origin = tab
	if not _G.__headless then tab.window.tabGroup.selectedWindow = tab.window end
	tab.window:validateToolbar()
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
	local player = {scope = ns.Scope.new(), page = WebPage.new(), origin = source,
		layout = VIEWS .. "layouts/VideoTab.etlua"}
	player.actions = {
		back = function() self:backFromVideo() end,
		navigationUnavailable = function() return false end,
		account = function() self.account:show(player.window) end,
		like = function() self:toggleMark(player, "liked") end,
		bookmark = function() self:toggleMark(player, "bookmarked") end,
		copyLink = function() ns.copyToClipboard(YouTube.watchURL(player.video.id)) end,
		browse = function()
			self:backFromVideo()
			player.origin.actions.browse()
		end,
		search = function(command, field)
			if command ~= "submit" then return false end
			self:newTab(player, field.stringValue)
			return true
		end,
		close = function()
			self.player = nil
			if player.origin then player.origin.window:validateToolbar() end
			if player.cancelDurations then player.cancelDurations() end
			if player.toolbarScope then player.toolbarScope:dispose() end
			player.scope:dispose()
			if #self.tabs == 0 then self.account:cancel() end
		end,
	}
	ns.Scope.withScope(player.scope, function()
		local config, refs = xml.renderFile(player.layout, self:toolbarData(player), ns)
		player.refs = refs
		local resources = function() return self.resources end
		player.content = Template.new(refs.player, VIEWS .. "pages/Player.etlua", ns)
		player.footer = Template.new(refs.footer, VIEWS .. "pages/PlayerFooter.etlua", ns, resources)
		player.rail = Template.new(refs.rail, VIEWS .. "pages/VideoRail.etlua", ns, resources)
		player.content:update({page = player.page})
		player.window = ns.Window(config)
		player.window:validateToolbar()
	end)
	player.page:observe(function(property, value)
		if property ~= "title" or self.player ~= player then return end
		local errorMessage = value:match("^Error: (.+)")
		if errorMessage then self:renderVideoDetails(player, errorMessage) end
	end)
	self.player = player
	source.window:addTabbedWindow(player.window)
	return player
end

function Controller:renderVideoDetails(player, message)
	local video = player.video
	player.footer:update({title = video.title, channel = video.channel or "",
		message = message, actions = player.actions})
end

function Controller:updateVideoRail(player, origin)
	if not origin then return end
	player.origin = origin
	local rows = origin.page.tab.rows
	if player.queueRows == rows then return end
	if player.cancelDurations then player.cancelDurations() end
	player.queueRows = rows
	local function render(durations)
		if self.player ~= player or player.queueRows ~= rows then return end
		local cards, actions = {}, {}
		for _, row in ipairs(rows) do
			table.insert(cards, {id = row.id, title = row.title, channel = row.channel,
				thumbnail = row.thumbnail, duration = durations[row.id] or row.duration})
			actions["play-" .. row.id] = function() self:play(row, player.origin) end
		end
		player.rail:update({rows = cards, actions = actions})
	end
	render({})
	player.cancelDurations = nil
	if self.api.durations then
		player.cancelDurations = ns.Scope.withScope(player.scope, function()
			return self.api:durations(rows, render)
		end)
	end
end

function Controller:play(row, origin)
	local url, headers = YouTube.embed(row.id)
	local player = self.player or self:showPlayer(origin or self:activeTab())
	if not _G.__headless then player.window.tabGroup.selectedWindow = player.window end
	self:updateVideoRail(player, origin)
	if player.video and player.video.id == row.id then return end
	player.video = row
	player.window.title = row.title
	self:updateToolbar(player)
	self:renderVideoDetails(player)
	player.page:loadURL(url, headers)
end

return Controller
