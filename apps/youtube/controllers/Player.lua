local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")
local WebPage = require("ui.webpage")
local Model = require("data.model")
local YouTube = require("apps.youtube.services.YouTube")
local ChannelUploads = require("apps.youtube.services.ChannelUploads")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")
local WatchDetails = require("apps.youtube.controllers.WatchDetails")
local LocalLibrary = require("apps.youtube.flows.LocalLibrary")
local Marks = require("apps.youtube.models.VideoMarks")
local Channels = require("apps.youtube.models.Subscriptions")
local Ratings = require("apps.youtube.models.VideoRatings")
local Playlists = require("apps.youtube.models.Playlists")
local Items = require("apps.youtube.models.PlaylistItems")

-- A window's watch page. It is a controller, not a route: it keeps one web
-- view playing while the pages beside it come and go, and its shelves and
-- comments arrive on their own. The window shows it over the page it was
-- opened from, so Back returns to that page as it was.
local Player = {}
Player.__index = Player

local VIEWS = "apps/youtube/views/"
local LAYOUT = VIEWS .. "layouts/Window.etlua"

function Player.new(tab)
	local root = tab.root
	local self = setmetatable({
		origin = tab, root = root, window = tab.window, scope = tab.scope, page = WebPage.new(),
		library = LocalLibrary({app = tab.app}),
	}, Player)
	self.actions = {
		back = tab.actions.back, canGoBack = tab.actions.canGoBack,
		forward = tab.actions.forward, canGoForward = tab.actions.canGoForward,
		browse = tab.actions.browse,
		hasVideo = function() return tab.watching == true end,
		canRate = function() return tab.watching == true and root.sync.ready end,
		canSubscribe = function() return root.sync.ready end,
		like = function() self:rate("like") end,
		dislike = function() self:rate("dislike") end,
		bookmark = function() self:toggleBookmark() end,
		watchLater = function() self:save(Items.watchLater) end,
		newVideoPlaylist = function() self:newPlaylist() end,
		subscribe = function() self:subscribe() end,
		channel = function() tab:show("channel", {channel = self.video.channelId, title = self.video.channel}) end,
		copyLink = function() ns.copyToClipboard(YouTube.watchURL(self.video.id)) end,
	}
	self.page:observe(function(property, failure)
		if property == "failure" and failure and tab.player == self then self:showMessage(failure) end
	end)
	return self
end

local function shelfTemplate(host, resources)
	return Template.new(host, VIEWS .. "sections/WatchShelf.etlua", ns, resources)
end

-- The watch page's own layout: a regular video, a Short, or a Short between
-- its neighbors.
function Player:arrange(short, pager, actions)
	actions.browse = self.actions.browse
	local _, refs = self.content:update({page = self.page, short = short, pager = pager, actions = actions})
	self.refs, self.short = refs, short
end

function Player:mount(short, pager, actions)
	local tab = self.origin
	local resources = function() return self.root.resources end
	ns.Scope.withScope(self.scope, function()
		self.content = Template.new(tab.watchHost, VIEWS .. "pages/Watch.etlua", ns, resources)
		self:arrange(short, pager, actions)
		local refs = self.refs
		self.footer = Template.new(refs.footer, VIEWS .. "pages/PlayerFooter.etlua", ns, resources)
		self.suggestions = shelfTemplate(refs.suggestions, resources)
		self.channelShelf = shelfTemplate(refs.moreFromChannel, resources)
		local details = Template.new(refs.watchDetails, VIEWS .. "pages/WatchDetails.etlua", ns, resources)
		self.details = WatchDetails.new(self.root.api, details, self.scope, ns.Scope.withScope, function(id, title)
			tab:show("channel", {channel = id, title = title})
		end)
	end)
end

-- Shows `video`, opened from the list `queue`. The same video keeps
-- playing; another one loads. `restoring` is Back or Forward returning to a
-- video already counted in the history.
function Player:display(video, queue, restoring)
	local tab = self.origin
	local short = video.isShort == true
	local pager = short and VideoFormat.shortPager(queue, video.id) or nil
	local actions = {}
	if pager then
		for side, neighbor in pairs({previous = pager.previous, next = pager.next}) do
			actions[side] = function() tab:play(neighbor, queue) end
		end
	end
	if not self.content then self:mount(short, pager, actions)
	elseif short or self.short then self:arrange(short, pager, actions) end
	local changed = not self.video or self.video.id ~= video.id
	self.video = video
	self:updateToolbar()
	if short then
		self.queue = nil
		self.refs.suggestions.hidden = true
	else
		self:updateSuggestions(queue)
	end
	if not changed then return end
	self.refs.footer.hidden = true
	self.footer:update({})
	self.refs.watchScroll:scrollTo("top")
	self.page:loadURL(YouTube.embed(video.id))
	self.details:open(video.id)
	self:updateChannelShelf()
	if not restoring then
		self.library:visit(video)
		self.root:refreshPages()
	end
end

local function showShelf(host, template, section, browse, play)
	host.hidden = #section.videos == 0
	if host.hidden then return end
	local actions = {["category-" .. section.slug] = browse}
	for _, row in ipairs(section.videos) do actions["play-" .. row.id] = function() play(row) end end
	template:update({section = section, actions = actions})
	template.refs.shelf1:scrollTo("top", false)
end

function Player:updateSuggestions(queue)
	local tab, id = self.origin, self.video.id
	if self.queue == queue and self.queueVideo == id then return end
	self.queue, self.queueVideo = queue, id
	showShelf(self.refs.suggestions, self.suggestions,
		{title = "Suggested", slug = "suggested", videos = VideoFormat.suggestions(queue, id)},
		function() tab:show("suggested", {video = id}) end,
		function(row) tab:play(row, queue) end)
end

function Player:updateChannelShelf()
	if self.cancelUploads then self.cancelUploads() end
	self.refs.moreFromChannel.hidden = true
	local tab, video = self.origin, self.video
	if self.short or not video.channelId or video.channelId == "" then return end
	self.cancelUploads = ns.Scope.withScope(self.scope, ChannelUploads.load, self.root.api, video.channelId,
		function(uploads, _, channel)
			if not uploads or not channel then return end
			local rows, seen = {}, {[video.id] = true}
			for _, row in ipairs(VideoFormat.regular(uploads)) do
				if not seen[row.id] then
					seen[row.id] = true
					table.insert(rows, row)
				end
			end
			showShelf(self.refs.moreFromChannel, self.channelShelf,
				{title = "More From " .. channel.title, slug = "channel", videos = rows,
					accessibilityLabel = "See all videos from " .. channel.title},
				function() tab:show("channel", {channel = channel.id, title = channel.title}) end,
				function(row) tab:play(row, rows) end)
		end)
end

-- The toolbar of the playing video, from the account's rows as they are.
function Player:toolbarData()
	local video, rating = self.video, Ratings:of(self.video.id)
	local actions, savePlaylists = {}, {}
	for name, action in pairs(self.actions) do actions[name] = action end
	for _, playlist in ipairs(Playlists:named()) do
		table.insert(savePlaylists, {id = playlist.id, name = playlist.name, saved = Items:has(playlist.id, video.id)})
		actions["save-to-" .. playlist.id] = function() self:save(playlist.id) end
	end
	return {resources = self.root.resources, actions = actions, toolbar = {}, watchData = {
		liked = rating == "like", disliked = rating == "dislike",
		shareURL = YouTube.watchURL(video.id), channelId = video.channelId,
		subscribed = video.channelId ~= nil and Channels:has(video.channelId),
		watchLaterSaved = Items:has(Items.watchLater, video.id), savePlaylists = savePlaylists,
		libraryDisabled = not self.root.sync.ready,
	}}
end

function Player:updateToolbar()
	if not self.origin.watching or not self.video then return end
	self.window.title, self.window.subtitle = self.video.title, self.video.channel or ""
	if self.toolbarScope then self.toolbarScope:dispose() end
	self.toolbarScope = ns.Scope.new()
	ns.Scope.withScope(self.toolbarScope, function()
		self.window:updateToolbar(xml.toolbarFile(LAYOUT, self:toolbarData(), ns))
	end)
end

-- What went wrong, under the video: a page that did not load, a change the
-- server refused.
function Player:showMessage(message)
	if not self.video then return end
	self.refs.footer.hidden = false
	self.footer:update({message = message})
end

-- Likes and dislikes are the account's; choosing the current one clears it.
function Player:rate(rating)
	if not self.root.sync.ready then return end
	local id = self.video.id
	if Ratings:of(id) == rating then rating = nil end
	local _, refusal = Ratings:rate(id, rating)
	if refusal then return ns.Alert({title = "Could not save rating", message = refusal, parent = self.window}) end
	self.root:libraryChanged()
end

-- Bookmarks stay on this Mac.
function Player:toggleBookmark()
	local ok, refusal = self.library:toggleBookmark(self.video)
	if not ok then return ns.Alert({title = refusal, parent = self.window}) end
	self.root:refreshPages()
end

-- Saves the playing video to the list `list`, or takes it out when it is there.
function Player:save(list)
	if not self.root.sync.ready then return end
	local id = self.video.id
	Items:set(list, id, not Items:has(list, id))
	self.root:libraryChanged()
end

function Player:subscribe()
	local channel = self.video.channelId
	if not channel or not self.root.sync.ready then return end
	local ok, refusal = Channels:set(channel, not Channels:has(channel))
	if not ok then return ns.Alert({title = "Could not save subscription", message = refusal, parent = self.window}) end
	self.root:libraryChanged()
end

function Player:newPlaylist()
	if not self.root.sync.ready then return end
	local id = self.video.id
	self.origin.sheets:askName({title = "New Playlist", name = "", confirm = "Create"}, function(name)
		local playlist, refusal = Playlists:create({name = name})
		if not playlist then
			return ns.Alert({title = "Could not create playlist", message = refusal, parent = self.window})
		end
		Items:set(playlist.id, id, true)
		self.root:libraryChanged()
	end)
end

function Player:close()
	if self.details then self.details:close() end
	if self.cancelUploads then self.cancelUploads() end
	if self.toolbarScope then self.toolbarScope:dispose() end
end

-- Code enters through these methods from the window's toolbar, the menu
-- bar and service callbacks: each runs with the app's store bound.
for name, method in pairs(Player) do
	if type(method) == "function" and name ~= "new" then
		Player[name] = function(self, ...)
			Model.bind(self.root.store)
			return method(self, ...)
		end
	end
end

return Player
