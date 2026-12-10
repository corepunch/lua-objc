local Template = require("ui.template")

local Navigation = {}
Navigation.__index = Navigation

local DESTINATIONS = {
	{id = "home", name = "Home", icon = "house"},
	{id = "shorts", name = "Shorts", icon = "play.rectangle"},
	{id = "forYou", name = "For You", icon = "sparkles"},
	{id = "search", name = "Search", icon = "magnifyingglass"},
	{id = "subscriptions", name = "Subscriptions", icon = "play.rectangle.on.rectangle"},
	{id = "channels", name = "Channels", icon = "person.2"},
	{section = true, title = "Library"},
	{id = "watchLater", name = "Watch Later", icon = "clock.badge.checkmark"},
	{id = "playlists", name = "Playlists", icon = "list.bullet"},
	{id = "history", name = "History", icon = "clock"},
	{id = "bookmarks", name = "Bookmarks", icon = "bookmark"},
}

function Navigation.new(xml, ns, resources, navigate, account)
	local self = setmetatable({}, Navigation)
	local destinations = {}
	for index, row in ipairs(DESTINATIONS) do
		local item = {}
		for key, value in pairs(row) do item[key] = value end
		if item.icon then item.iconTint = "accent" end
		destinations[index] = item
	end
	local view, refs = xml.renderFile("apps/youtube/views/layouts/Sidebar.etlua", {
		destinations = destinations, resources = resources(),
		actions = {navigate = function(_, _, row)
			if row and row.id and row.id ~= self.selected then navigate(row.id) end
		end},
	}, ns)
	self.view, self.list = view, refs.sidebar
	self.footer = Template.new(refs.accountFooter, "apps/youtube/views/components/SidebarAccount.etlua", ns, resources)
	self.account = account
	return self
end

function Navigation:updateAccount(profile)
	self.footer:update({profile = profile, actions = {account = self.account}})
end

function Navigation:select(id)
	self.selected = id
	for index, row in ipairs(DESTINATIONS) do
		if row.id == id then
			if self.list.documentView.selectedRow ~= index - 1 then self.list:selectRow(index - 1, false) end
			return
		end
	end
	self.list:selectRow(nil, false)
end

return Navigation
