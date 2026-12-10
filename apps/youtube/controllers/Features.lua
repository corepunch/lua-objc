local Model = require("data.model")
local xml = require("ui.xml")
local Json = require("data.appwrite.json")
local Rows = require("data.appwrite.rows")
local Playlists = require("apps.youtube.models.Playlists")
local Items = require("apps.youtube.models.PlaylistItems")
local Groups = require("apps.youtube.models.SubscriptionGroups")
local Preferences = require("apps.youtube.models.Preferences")
local Discovery = require("apps.youtube.models.Discovery")
local VideoFormat = require("apps.youtube.models.VideoFormat")
local ChannelUploads = require("apps.youtube.services.ChannelUploads")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local History = require("apps.youtube.models.RemoteHistory")
require("apps.youtube.models.Dismissals")

local Features = {}
Features.__index = Features
local TABLES = {"playlists", "playlist-items", "subscription-groups", "preferences", "video-dismissals", "watch-events"}

local function records(rows)
	local result = {}
	for _, row in ipairs(rows) do
		table.insert(result, (Rows.record(row)))
	end
	return result
end

function Features.new(options)
	return setmetatable({options = options, ready = false, tabs = {}, generation = 0}, Features)
end

function Features:load(done)
	self.generation = self.generation + 1
	local generation, remaining = self.generation, #TABLES
	self.ready, self.error = false, nil
	for _, name in ipairs(TABLES) do self.options.store[name] = {} end
	for _, tab in ipairs(self.options.tabs) do
		if tab.featurePage ~= "channel" then
			self:cancel(tab)
			tab.featureRows, tab.featureState = {}, "loading"
		end
	end
	self:refreshTabs()
	if not self.options.online.account.user then
		self.error = "Connect to Appwrite to use your synced library."
		return self:refreshTabs()
	end
	for _, name in ipairs(TABLES) do
		self.options.online:list(name, Model.bound(self.options.store, function(rows, message)
			if self.generation ~= generation then return end
			if rows then self.options.store[name] = rows else self.error = message end
			remaining = remaining - 1
			if remaining == 0 then
				self.ready = self.error == nil
				self:refreshTabs()
				if done then done() end
			end
		end))
	end
end

function Features:refreshTabs()
	for _, tab in ipairs(self.options.tabs) do
		if tab.featurePage and not tab.watching then
			if tab.featurePage == "channel" then self:render(tab)
			else self:show(tab, tab.featurePage, tab.featureId) end
		end
	end
end

function Features:write(tab, kind, id, value, done)
	if tab.featureBusy then return end
	local user = self.options.online.account.user
	tab.featureBusy, tab.featureError = true, nil
	self:render(tab)
	self.options.online:write(kind, id, value, function(ok, message, result)
		tab.featureBusy = false
		if self.options.online.account.user ~= user then return end
		if not ok then tab.featureError = message; return self:render(tab) end
		if done then done(result) end
		self:load()
	end)
end

function Features:catalog(done)
	local generation = self.generation
	return self.options.online:command({kind = "catalog"}, Model.bound(self.options.store, function(ok, message, result)
		if self.generation ~= generation then return end
		if not ok then return done(nil, message) end
		if type(result.channels) ~= "table" or type(result.videos) ~= "table" then
			return done(nil, "The catalog returned an unreadable response.")
		end
		self.options.store["catalog-channels"], self.options.store["catalog-videos"] = records(result.channels), records(result.videos)
		done(true)
	end))
end

function Features:cancel(tab)
	self:dismissSheet(tab)
	local pending = tab.featurePending
	tab.featurePending = nil
	if pending then
		tab.featureBusy = false
		if pending.cancel then pending.cancel() end
	end
end

function Features:dismissSheet(tab)
	if tab.featureSheet then self.options.ns.dismiss(tab.featureSheet) end
	tab.featureSheet, tab.featureSheetRefs, tab.featureSheetActions = nil, nil, nil
end

function Features:presentSheet(tab, view, data, actions)
	self:dismissSheet(tab)
	actions.cancel = function() self:dismissSheet(tab) end
	data.resources, data.actions = self.options.resources, actions
	local sheet, refs = self.options.ns.presentSheet(function()
		return xml.renderFile("apps/youtube/views/sheets/" .. view .. ".etlua", data, self.options.ns)
	end, {parent = tab.window, presentationStyle = "formSheet"})
	tab.featureSheet, tab.featureSheetRefs, tab.featureSheetActions = sheet, refs, actions
end

function Features:editName(tab, title, name, confirmTitle, done)
	local draft = name or ""
	local actions = {
		editName = function(value) draft = value end,
		confirm = function()
			self:dismissSheet(tab)
			done(draft)
		end,
	}
	self:presentSheet(tab, "Name", {title = title, name = draft, confirmTitle = confirmTitle}, actions)
end

function Features:channels(done)
	local ids, channels, cancel, cancelled = {}, {}, nil, false
	for channelId in pairs(self.options.channels()) do table.insert(ids, channelId) end
	table.sort(ids)
	local function batch(offset)
		if cancelled then return end
		if offset > #ids then return done(channels) end
		local current = {}
		for index = offset, math.min(offset + 49, #ids) do table.insert(current, ids[index]) end
		cancel = self.options.api:channels(current, function(rows, message)
			if cancelled then return end
			if not rows then return done(nil, message) end
			for _, row in ipairs(rows) do table.insert(channels, row) end
			batch(offset + 50)
		end)
	end
	batch(1)
	return function() cancelled = true; if cancel then cancel() end end
end

function Features:openGroup(tab, group)
	local generation = self.generation
	self:cancel(tab)
	tab.featureBusy = true
	self:render(tab)
	local pending = {}
	tab.featurePending = pending
	pending.cancel = self:channels(function(rows, message)
		if generation ~= self.generation or tab.featurePending ~= pending then return end
		tab.featurePending, tab.featureBusy = nil, false
		if not rows then tab.featureError = message; return self:render(tab) end
		local members = {}
		for _, id in ipairs(group.channelIds) do members[id] = true end
		local draft = group.name
		local actions = {
			editName = function(value) draft = value end,
			confirm = function()
				local ids = {}
				for _, row in ipairs(rows) do if members[row.id] then table.insert(ids, row.id) end end
				self:dismissSheet(tab)
				self:write(tab, "group", group.id, {name = draft, channelIds = ids})
			end,
		}
		for _, row in ipairs(rows) do actions["membership-" .. row.id] = function(value) members[row.id] = value end end
		self:render(tab)
		self:presentSheet(tab, "Management", {mode = "group", heading = "Edit Subscription Group",
			name = group.name, rows = rows, members = members}, actions)
	end)
end

function Features:preferences()
	Model.bind(self.options.store)
	return Preferences:all()[1] or {historyEnabled = false, interests = {}}
end

function Features:show(tab, page, id, channel)
	Model.bind(self.options.store)
	self.options.hideVideo(tab)
	tab.page:cancel()
	self:cancel(tab)
	if page == "channel" and (channel or id ~= tab.featureId) then tab.featureChannel = channel end
	tab.featurePage, tab.featureId = page, id
	tab.featureError, tab.featureNotice, tab.featureRows = nil, nil, {}
	tab.featureRename = nil
	tab.featureState = self.error and "error" or self.ready and "results" or "loading"
	if not self.ready and page ~= "channel" then tab.featureError = self.error; return self:render(tab) end
	local pending = {}
	local function loaded(rows, message, notice)
		if tab.featurePending ~= pending then return end
		tab.featurePending = nil
		if page == "forYou" or page == "channel" or page == "groupFeed" then rows = VideoFormat.regular(rows) end
		tab.featureRows, tab.featureError, tab.featureNotice = rows or {}, message, notice
		tab.featureState = message and "error" or "results"
		tab.page.tab:finish(rows or {}, message)
		self:render(tab)
	end
	if page == "forYou" then
		tab.featureState, tab.featurePending = "loading", pending
		local cancelDetails
		local cancelCatalog = self:catalog(function(ok, message)
			if tab.featurePending ~= pending then return end
			if not ok then return loaded(nil, message) end
			cancelDetails = self.options.api:withPlaybackDetails(Discovery:recommendations(), loaded)
		end)
		pending.cancel = function()
			if cancelDetails then cancelDetails() elseif cancelCatalog then cancelCatalog() end
		end
	elseif page == "groupFeed" then
		local group = Groups:find(id)
		if not group then tab.featureState, tab.featureError = "error", "This subscription group no longer exists."
		else
			local channels = {}
			for _, channelId in ipairs(group.channelIds) do table.insert(channels, {channelId = channelId}) end
			local feed = Subscriptions.new(self.options.api, {list = function(_, _, done) done(channels) end})
			tab.featureState, tab.featurePending = "loading", pending
			pending.cancel = feed:load(loaded)
		end
	elseif page == "watchLater" or page == "playlist" then
		local playlist = page == "watchLater" and Playlists:find({kind = "watchLater"}) or Playlists:find(id)
		tab.featurePlaylist = playlist
		local ids = {}
		for _, item in ipairs(playlist and Items:select({playlistId = playlist.id}, {order = "createdAt asc"}) or {}) do
			table.insert(ids, item.videoId)
		end
		tab.featureState, tab.featurePending = "loading", pending
		pending.cancel = self.options.api:videos(ids, function(rows, message)
			local notice = rows and #rows < #ids and (#ids - #rows) .. " saved videos are unavailable on YouTube." or nil
			loaded(rows, message, notice)
		end)
	elseif page == "channel" then
		tab.featureState, tab.featurePending = "loading", pending
		pending.cancel = ChannelUploads.load(self.options.api, id, function(rows, message, found)
			if tab.featurePending ~= pending then return end
			if found then tab.featureChannel = found end
			loaded(rows, message)
		end)
	elseif page == "channels" then
		tab.featureState, tab.featurePending = "loading", pending
		pending.cancel = self:channels(loaded)
	end
	self:render(tab)
end

function Features:render(tab)
	if not tab.featurePage or tab.watching then return end
	Model.bind(self.options.store)
	local page, rows = tab.featurePage, tab.featureRows or {}
	local playlist, group = tab.featurePlaylist, Groups:find(tab.featureId)
	local undo = tab.featureUndo
	if undo and (undo.user ~= self.options.online.account.user or undo.page ~= page or undo.featureId ~= tab.featureId) then
		tab.featureUndo, undo = nil, nil
	end
	local title = page == "forYou" and "For You" or page == "watchLater" and "Watch Later"
		or page == "playlist" and (playlist and playlist.name or "Playlist")
		or page == "playlists" and "Playlists" or page == "channels" and "Channels"
		or page == "channel" and (tab.featureChannel and tab.featureChannel.title or "Channel")
		or page == "groupFeed" and (group and group.name or "Subscription Group") or "Channels"
	local videoAction = page == "forYou" and "dismiss" or (page == "watchLater" or page == "playlist") and "remove" or nil
	local videoActionTitle = page == "forYou" and "Not interested" or "Remove from " .. title
	local actions = {
		browse = function() tab.actions.browse() end,
		retryFeature = function()
			if self.ready or page == "channel" then self:show(tab, page, tab.featureId) else self:load() end
		end,
		openPreferences = self.options.openSettings,
		undoVideoRemoval = function()
			if not undo or tab.featureUndo ~= undo or self.options.online.account.user ~= undo.user then return end
			self:write(tab, undo.kind, undo.videoId, undo.value, function() tab.featureUndo = nil end)
		end,
		createPlaylist = function()
			self:editName(tab, "New Playlist", "", "Create", function(name)
				self:write(tab, "playlist", nil, {name = name})
			end)
		end,
		createGroup = function()
			self:editName(tab, "New Group", "", "Create", function(name)
				self:write(tab, "group", nil, {name = name, channelIds = {}})
			end)
		end,
		renamePlaylist = function()
			self:editName(tab, "Rename Playlist", playlist.name, "Save", function(name)
				self:write(tab, "playlist", playlist.id, {name = name})
			end)
		end,
		deletePlaylist = function()
			local response = self.options.ns.Alert({title = "Delete Playlist?", message = "Its saved videos are removed from this playlist only.",
				parent = tab.window, buttons = {"Cancel", "Delete"}})
			if response == 2 then self:write(tab, "playlist", playlist.id, nil, function() tab.featurePage = "playlists" end) end
		end,
		deleteGroup = function()
			local response = self.options.ns.Alert({title = "Delete Group?", message = "Your subscriptions will not be removed.",
				parent = tab.window, buttons = {"Cancel", "Delete"}})
			if response == 2 then self:write(tab, "group", group.id, nil, function() tab.featurePage = "channels" end) end
		end,
		editGroup = function() self:openGroup(tab, group) end,
		subscribeChannel = function() self.options.subscribe(tab, tab.featureChannel) end,
	}
	local playlists = page == "playlists" and Playlists:select({kind = "playlist"}, {order = "name asc"}) or {}
	local groups = page == "channels" and Groups:select(nil, {order = "name asc"}) or {}
	for _, item in ipairs(playlists) do
		actions["playlist-" .. item.id] = function() self.options.navigateFeature(tab, "playlist", item.id) end
	end
	for _, item in ipairs(groups) do
		actions["group-" .. item.id] = function() self.options.navigateFeature(tab, "groupFeed", item.id) end
		actions["edit-" .. item.id] = function() self:openGroup(tab, item) end
	end
	for _, row in ipairs(rows) do
		if page == "channels" then
			actions["channel-" .. row.id] = function() self.options.navigateFeature(tab, "channel", row.id, row) end
		else
			actions["play-" .. row.id] = function() self.options.play(row, tab) end
			actions["dismiss-" .. row.id] = function() self:write(tab, "dismissal", row.id, true) end
			if page == "watchLater" or page == "playlist" then
				actions["remove-" .. row.id] = function()
					local watchLater = page == "watchLater"
					local kind = watchLater and "watch-later" or "playlist-item"
					local value = false
					local restore = true
					if not watchLater then
						value, restore = {playlistId = playlist.id, add = false}, {playlistId = playlist.id, add = true}
					end
					local featureId, user = tab.featureId, self.options.online.account.user
					self:write(tab, kind, row.id, value, function()
						tab.featureUndo = {kind = kind, videoId = row.id, value = restore, page = page, featureId = featureId, user = user}
					end)
				end
			end
			if videoAction then
				local action = actions[videoAction .. "-" .. row.id]
				actions["context-" .. row.id] = function()
					return {{title = videoActionTitle, action = action, disabled = tab.featureBusy == true}}
				end
			end
		end
	end
	local data = {featurePage = page, heading = title, rows = rows,
		playlist = page == "playlist" and playlist or nil, playlists = playlists, groups = groups,
		hasGroup = group ~= nil, channel = page == "channel" and tab.featureChannel or nil,
		subscribed = tab.featureChannel and self.options.channels()[tab.featureChannel.id] == true,
		state = tab.featureState, message = tab.featureError or self.error, notice = tab.featureNotice,
		canUndoRemoval = undo ~= nil, videoAction = videoAction, videoActionTitle = videoActionTitle,
		busy = tab.featureBusy == true, actions = actions}
	tab.results:update({featurePage = page, featureData = data, actions = actions})
	tab.searching = false
	self.options.showChrome(tab, title, data)
	tab.navigation:select(page == "playlist" and "playlists"
		or (page == "groupFeed" or page == "channel") and "channels" or page)
end

function Features:saveHistory(video)
	Model.bind(self.options.store)
	local preference = Preferences:all()[1]
	if not self.ready or not preference or not preference.historyEnabled or not video.channelId then return end
	local user = self.options.online.account.user
	self.options.online:write("history", video.id, {channelId = video.channelId}, function(ok, message)
		if self.options.online.account.user ~= user then return end
		if not ok then io.stderr:write("Could not save synced watch history: ", tostring(message), "\n") end
		if ok then
			Model.bind(self.options.store)
			local current = Preferences:all()[1]
			if current and current.historyEnabled then History:remember(video, os.date("!%Y-%m-%dT%H:%M:%SZ")) end
		end
	end)
end

return Features
