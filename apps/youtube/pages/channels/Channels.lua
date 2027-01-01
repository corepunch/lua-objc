local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Topics = require("apps.youtube.pages.TopicRoute")
local Channels = require("apps.youtube.models.Subscriptions")
local Groups = require("apps.youtube.models.SubscriptionGroups")

-- The channels an account follows, a channel, and a group of channels.

-- The subscribed channels and the groups they are sorted into. The groups
-- are the model's; YouTube names the channels.
local ChannelList = Routes.extend(Videos, {view = "pages/shared/Library"})
local STEP = 4
function ChannelList:init()
	Videos.init(self)
	self.shelves = Routes.extend(Topics, {app = self.app, topics = {}})
	self.shelves:init()
	self.limit = STEP
end
function ChannelList:focus(params, restoring)
	Videos.focus(self, params, restoring)
	if not restoring then self.limit = STEP end
	self.shelves:focus(params, restoring)
end
function ChannelList:deactivate()
	Videos.deactivate(self)
	self.shelves:deactivate()
end
function ChannelList:more()
	if not self.pending and self.limit < #self.ids then
		self.limit = self.limit + STEP
	end
end
function ChannelList:wanted()
	self.ids = Channels:channelIds()
	local key, state, message = self:libraryKey(table.concat(self.ids, ","), Channels)
	if key ~= self.source then
		self.shelves:forget()
		self.source, self.names, self.limit = key, {}, STEP
	end
	if not key then return nil, state, message end
	return key .. ":" .. self.limit
end
function ChannelList:fetch(done, early)
	local rows, missing = {}, {}
	for i = 1, math.min(self.limit, #self.ids) do
		local id = self.ids[i]
		if self.names[id] then table.insert(rows, self.names[id])
		else table.insert(missing, id) end
	end
	if #missing == 0 then return done(rows) end
	if #rows > 0 then early(table.move(rows, 1, #rows, 1, {})) end
	local names = self.names
	return self.app.api:channels(missing, function(found, message)
		if not found then return done(nil, message) end
		for _, row in ipairs(found) do names[row.id] = row end
		for _, id in ipairs(missing) do
			table.insert(rows, names[id] or {id = id, title = id})
		end
		done(rows)
	end)
end
function ChannelList:before()
	Videos.before(self)
	local shelves = self.shelves
	if shelves.source ~= self.rows then
		shelves.source, shelves.topics = self.rows, {}
		for i, row in ipairs(self.rows) do
			shelves.topics[i] = {slug = row.id, channels = {row.id}}
		end
	end
	shelves.shown = #self.rows
	shelves:before()
end
function ChannelList:data(state)
	local data = Videos.data(self, state)
	data.groups, data.playlists, data.toolbar = {}, {}, {view = "pages/channels/ListToolbar"}
	local handlers = {}
	data.shelves = self.shelves.rows
	data.loadingShelves = self.shelves.pending
	data.lastShelf = 0
	for index, row in ipairs(data.rows) do
		local videos = data.shelves[row.id]
		if videos and #videos > 0 then data.lastShelf = index end
	end
	if self:library(Groups) then
		for _, group in ipairs(Groups:named()) do
			table.insert(data.groups, {id = group.id, name = group.name})
			handlers["group-" .. group.id] = function() self.app.show("group", {group = group.id}) end
			handlers["edit-" .. group.id] = function() self:flow("Groups"):edit(group) end
		end
	end
	for _, row in ipairs(data.rows) do
		local videos = data.shelves[row.id]
		for _, video in ipairs(videos or {}) do
			handlers["play-" .. video.id] = function(_, _, commandClick) self.app.play(video, videos, commandClick) end
		end
		handlers["channel-" .. row.id] = function() self.app.show("channel", {channel = row.id, title = row.title}) end
	end
	data.handlers = handlers
	if (data.state == "empty" or data.state == "loading") and #data.groups > 0 then data.state = "results" end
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
function Channel:fetch(done, early)
	local id = self.args.channel
	return self.app.uploads(id, function(rows, message, channel)
		if channel then self.titles[id], self.description = channel.title, channel.description end
		done(rows, message)
	end, function(rows, notice, channel)
		if channel then self.titles[id], self.description = channel.title, channel.description end
		if early then early(rows, notice) end
	end)
end
function Channel:title() return self.titles[self.args.channel] end
function Channel:data(state)
	local data = Videos.data(self, state)
	local id = self.args.channel
	data.description = data.state == "results" and self.description ~= "" and self.description or nil
	data.toolbar = {view = "pages/channels/ChannelToolbar",
		subscribed = Channels:has(id), url = self.app.channelURL(id)}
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
	local group = self:library(Groups) and self:group()
	if self:library(Groups) and not group then return nil, "error", "This subscription group no longer exists." end
	return self:libraryKey(group and (group.id .. ":" .. table.concat(group.channelIds, ",")) or "", Groups)
end
function Group:fetch(done, early)
	return self.app.feed(self:group().channelIds):load(done, early)
end
function Group:title()
	local group = self:library(Groups) and self:group()
	return group and group.name or nil
end
function Group:data(state)
	local data = Videos.data(self, state)
	if self:library(Groups) and self:group() then data.toolbar = {view = "pages/channels/GroupToolbar"} end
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

return {channels = ChannelList, channel = Channel, group = Group}
