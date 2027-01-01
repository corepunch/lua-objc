local Routes = require("data.routes")
local Videos = require("apps.youtube.pages.VideoRoute")
local Channels = require("apps.youtube.models.Subscriptions")
local Groups = require("apps.youtube.models.SubscriptionGroups")

-- The channels an account follows, a channel, and a group of channels.

-- The subscribed channels and the groups they are sorted into. The groups
-- are the model's; YouTube names the channels.
local ChannelList = Routes.extend(Videos, {view = "pages/shared/Library"})
function ChannelList:wanted() return self:libraryKey(table.concat(Channels:channelIds(), ",")) end
function ChannelList:fetch(done) return self.app.api:channels(Channels:channelIds(), done) end
function ChannelList:data(state)
	local data = Videos.data(self, state)
	data.groups, data.playlists, data.toolbar = {}, {}, {view = "pages/channels/ListToolbar"}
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
	local group = self:library() and self:group()
	if self:library() and not group then return nil, "error", "This subscription group no longer exists." end
	return self:libraryKey(group and (group.id .. ":" .. table.concat(group.channelIds, ",")) or "")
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
	if self:library() and self:group() then data.toolbar = {view = "pages/channels/GroupToolbar"} end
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
