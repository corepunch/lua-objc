local Routes = require("data.routes")
local Route = require("apps.youtube.pages.Route")
local Videos = require("apps.youtube.pages.VideoRoute")
local Channels = require("apps.youtube.models.Subscriptions")
local Groups = require("apps.youtube.models.SubscriptionGroups")
local Playlists = require("apps.youtube.models.Playlists")
local Items = require("apps.youtube.models.PlaylistItems")
local Dismissals = require("apps.youtube.models.Dismissals")

-- What an account follows and keeps: its subscriptions and their groups, For
-- You, its playlists and Watch Later. The rows are the models'; YouTube is
-- asked only for what the rows name (a channel's uploads, a video's title).

-- The key of a page that waits for the account's rows: nil and the state to
-- show until they are in.
local function library(page, rest)
	local generation, state, message = page:library()
	if not generation then return nil, state, message end
	return generation .. ":" .. rest
end

-- A row's "More" menu with one item, which runs the page's action `name`.
local function menu(page, title, name)
	return function() return {{title = title, action = function() page.app.perform(name) end}} end
end

local Subscriptions = Routes.extend(Videos, {regular = true})
function Subscriptions:wanted() return library(self, table.concat(Channels:channelIds(), ",")) end
function Subscriptions:fetch(done, early) return self.app.subscriptions:load(done, early) end
function Subscriptions:data(state)
	local data = Videos.data(self, state)
	-- Early rows are on screen while the rest of the feed arrives.
	data.refreshing = self.pending ~= nil and data.state == "results"
	return data
end

local ForYou = Routes.extend(Videos, {regular = true, queries = {openPreferences = true}})
function ForYou:wanted() return library(self, "recommendations") end
function ForYou:fetch(done)
	local cancelDetails
	local cancel = self.app.recommendations:load(function(rows, message)
		if not rows then return done(nil, message) end
		cancelDetails = self.app.api:withPlaybackDetails(rows, done)
	end)
	return function()
		if cancelDetails then cancelDetails() elseif cancel then cancel() end
	end
end
-- A dismissed video is hidden by its row, so one the server refuses to
-- dismiss is back when that row is.
function ForYou:list()
	local rows = {}
	for _, row in ipairs(self.rows) do
		if not Dismissals:find({videoId = row.id}) then table.insert(rows, row) end
	end
	return rows
end
function ForYou:data(state)
	local data = Videos.data(self, state)
	data.videoAction, data.videoActionTitle, data.toolbar = "dismiss", "Not interested", {discovery = true}
	for _, row in ipairs(data.rows) do
		data.handlers["dismiss-" .. row.id] = function() Dismissals:dismiss(row.id) end
		data.handlers["context-" .. row.id] = menu(self, data.videoActionTitle, "dismiss-" .. row.id)
	end
	return data
end
function ForYou:openPreferences() self.app.openSettings() end

-- <Page playlist="watch-later">, and /playlist/<id>. The saved items are the
-- model's; YouTube is asked for the videos they name that the page has not
-- seen, so removing one, or putting it back, asks nothing.
local Playlist = Routes.extend(Videos, {})
function Playlist:init()
	Videos.init(self)
	self.videos, self.known = {}, {}
end
function Playlist:focus(params, restoring)
	Videos.focus(self, params, restoring)
	if not restoring then self.videos, self.known, self.undo = {}, {}, nil end
end
function Playlist:listId()
	return self.params.playlist or self.args.playlist
end
function Playlist:playlist()
	return not self.params.playlist and Playlists:find(self.args.playlist) or nil
end
function Playlist:missing()
	local missing = {}
	for _, id in ipairs(Items:videoIds(self:listId())) do
		if not self.known[id] then table.insert(missing, id) end
	end
	return missing
end
function Playlist:wanted()
	if not self.params.playlist and self:library() and not self:playlist() then
		return nil, "error", "This playlist no longer exists."
	end
	return library(self, self:listId() .. ":" .. table.concat(self:missing(), ","))
end
function Playlist:fetch(done)
	local ids = self:missing()
	return self.app.api:videos(ids, function(rows, message)
		if rows then
			for _, id in ipairs(ids) do self.known[id] = true end
			for _, row in ipairs(rows) do self.videos[row.id] = row end
		end
		done(rows, message)
	end)
end
function Playlist:loaded(_, message)
	self.message = message
	self.state = message and "error" or "results"
end
function Playlist:list()
	local rows = {}
	if self.state == "error" or not self:library() then return rows end
	for _, id in ipairs(Items:videoIds(self:listId())) do
		if self.videos[id] then table.insert(rows, self.videos[id]) end
	end
	return rows
end
function Playlist:title()
	local playlist = self:playlist()
	return playlist and playlist.name or nil
end
function Playlist:data(state)
	local data = Videos.data(self, state)
	local list, playlist = self:listId(), self:playlist()
	local unavailable = 0
	if data.state ~= "loading" and data.state ~= "error" then
		for _, id in ipairs(Items:videoIds(list)) do
			if self.known[id] and not self.videos[id] then unavailable = unavailable + 1 end
		end
	end
	if unavailable > 0 then data.notice = unavailable .. " saved videos are unavailable on YouTube." end
	if self.undo and self.undo.list ~= list then self.undo = nil end
	data.canUndoRemoval = self.undo ~= nil
	data.videoAction, data.videoActionTitle = "remove", "Remove from " .. (data.title or self.params.title or "Playlist")
	for _, row in ipairs(data.rows) do
		data.handlers["remove-" .. row.id] = function()
			Items:set(list, row.id, false)
			self.undo = {list = list, videoId = row.id}
		end
		data.handlers["context-" .. row.id] = menu(self, data.videoActionTitle, "remove-" .. row.id)
	end
	if playlist then data.toolbar = {edit = "playlist"} end
	return data
end
function Playlist:undoVideoRemoval()
	local undo = Routes.assert(self.undo, "There is nothing to undo.")
	self.undo = nil
	Items:set(undo.list, undo.videoId, true)
end
function Playlist:renamePlaylist()
	local playlist = Routes.assert(self:playlist(), "This playlist no longer exists.")
	self.app.askName({title = "Rename Playlist", name = playlist.name, confirm = "Save"}, "savePlaylistName")
end
function Playlist:savePlaylistName(name)
	local playlist = Routes.assert(self:playlist(), "This playlist no longer exists.")
	Routes.assert(playlist:update({name = name}))
end
function Playlist:deletePlaylist()
	local playlist = Routes.assert(self:playlist(), "This playlist no longer exists.")
	local confirmed = self.app.confirm({title = "Delete Playlist?", confirm = "Delete",
		message = "Its saved videos are removed from this playlist only."})
	if not confirmed then return end
	playlist:remove()
	self.app.show("playlists")
end

-- The account's playlists, by name. Nothing is fetched.
local PlaylistList = Routes.extend(Route, {view = "pages/Library", queries = {canEditLibrary = true}})
function PlaylistList:data(state)
	local ready, waiting, message = self:library()
	local playlists, handlers = {}, {}
	for _, playlist in ipairs(ready and Playlists:named() or {}) do
		table.insert(playlists, {id = playlist.id, name = playlist.name})
		handlers["playlist-" .. playlist.id] = function() self.app.show("playlist", {playlist = playlist.id}) end
	end
	return {
		state = waiting or (#playlists > 0 and "results" or "empty"), message = message, failure = state.error,
		playlists = playlists, groups = {}, rows = {}, toolbar = {create = "playlist"}, handlers = handlers,
	}
end
function PlaylistList:newPlaylist()
	self.app.askName({title = "New Playlist", name = "", confirm = "Create"}, "createPlaylist")
end
function PlaylistList:createPlaylist(name)
	Routes.assert(Playlists:create({name = name}))
end

-- The subscribed channels and the groups they are sorted into. The groups
-- are the model's; YouTube names the channels.
local ChannelList = Routes.extend(Videos, {view = "pages/Library"})
function ChannelList:wanted() return library(self, table.concat(Channels:channelIds(), ",")) end
function ChannelList:fetch(done) return self.app.api:channels(Channels:channelIds(), done) end
function ChannelList:data(state)
	local data = Videos.data(self, state)
	data.groups, data.playlists, data.toolbar = {}, {}, {create = "group"}
	local handlers = {}
	if self:library() then
		for _, group in ipairs(Groups:named()) do
			table.insert(data.groups, {id = group.id, name = group.name})
			handlers["group-" .. group.id] = function() self.app.show("group", {group = group.id}) end
			handlers["edit-" .. group.id] = function() self:flow("Groups"):edit(group) end
		end
	end
	for _, row in ipairs(data.rows) do
		handlers["channel-" .. row.id] = function() self.app.show("channel", {channel = row.id, title = row.title}) end
	end
	data.handlers = handlers
	if data.state == "empty" and #data.groups > 0 then data.state = "results" end
	return data
end
function ChannelList:newGroup()
	self.app.askName({title = "New Group", name = "", confirm = "Create"}, "createGroup")
end
function ChannelList:createGroup(name)
	Routes.assert(Groups:create({name = name, channelIds = {}}))
end
function ChannelList:saveGroup(id, name, channelIds)
	self:flow("Groups"):save(id, name, channelIds)
end

-- /channel/<id>: a channel's recent uploads. Public: it needs no account.
local Channel = Routes.extend(Videos, {regular = true, queries = {canSubscribeChannel = true}})
function Channel:init()
	Videos.init(self)
	self.titles = {}
end
-- Whoever opens a channel usually knows its name: the page is titled before
-- YouTube answers.
function Channel:focus(params, restoring)
	if params.title then self.titles[params.channel] = params.title end
	Videos.focus(self, {channel = params.channel}, restoring)
end
function Channel:wanted() return self.args.channel end
function Channel:fetch(done)
	local id = self.args.channel
	return self.app.uploads(id, function(rows, message, channel)
		if channel then self.titles[id], self.description = channel.title, channel.description end
		done(rows, message)
	end)
end
function Channel:title() return self.titles[self.args.channel] end
function Channel:data(state)
	local data = Videos.data(self, state)
	local id = self.args.channel
	data.description = data.state == "results" and self.description ~= "" and self.description or nil
	data.toolbar = {channel = {subscribed = Channels:has(id), url = self.app.channelURL(id)}}
	return data
end
function Channel:canSubscribeChannel() return self.app.account().ready end
function Channel:subscribeChannel()
	if not self.app.account().ready then return end
	local id = self.args.channel
	Routes.assert(Channels:set(id, not Channels:has(id)))
end

-- /group/<id>: the recent uploads of a group's channels.
local Group = Routes.extend(Videos, {regular = true})
function Group:group() return Groups:find(self.args.group) end
function Group:wanted()
	local group = self:library() and self:group()
	if self:library() and not group then return nil, "error", "This subscription group no longer exists." end
	return library(self, group and (group.id .. ":" .. table.concat(group.channelIds, ",")) or "")
end
function Group:fetch(done)
	return self.app.feed(self:group().channelIds):load(done)
end
function Group:title()
	local group = self:library() and self:group()
	return group and group.name or nil
end
function Group:data(state)
	local data = Videos.data(self, state)
	if self:library() and self:group() then data.toolbar = {edit = "group"} end
	return data
end
function Group:editGroup()
	self:flow("Groups"):edit(Routes.assert(self:group(), "This subscription group no longer exists."))
end
function Group:saveGroup(id, name, channelIds)
	self:flow("Groups"):save(id, name, channelIds)
end
function Group:deleteGroup()
	local group = Routes.assert(self:group(), "This subscription group no longer exists.")
	local confirmed = self.app.confirm({title = "Delete Group?", confirm = "Delete",
		message = "Your subscriptions will not be removed."})
	if not confirmed then return end
	group:delete()
	self.app.show("channels")
end

return {
	subscriptions = Subscriptions, forYou = ForYou, playlist = Playlist, playlists = PlaylistList,
	channels = ChannelList, channel = Channel, group = Group,
}
