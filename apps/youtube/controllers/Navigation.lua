local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")

-- A window's sidebar: the pages the manifest lists, and the account button
-- under them.
local Navigation = {}
Navigation.__index = Navigation

local VIEWS = "apps/youtube/views/"

-- A header per titled section, then its pages.
local function rows(manifest)
	local list = {}
	for _, section in ipairs(manifest.sections) do
		if section.title then table.insert(list, {section = true, title = section.title}) end
		for _, page in ipairs(section.pages) do
			table.insert(list, {id = page.id, name = page.title, icon = page.icon, iconTint = "accent"})
		end
	end
	return list
end

-- `navigate(id)` shows a page; `account()` opens the account page.
function Navigation.new(manifest, resources, navigate, account)
	local self = setmetatable({rows = rows(manifest), account = account}, Navigation)
	local view, refs = xml.renderFile(VIEWS .. "layouts/Sidebar.etlua", {
		destinations = self.rows, resources = resources,
		-- Selecting the row a page selected itself is not a navigation.
		actions = {navigate = function(_, _, row)
			if row and row.id and row.id ~= self.selected then navigate(row.id) end
		end},
	}, ns)
	self.view, self.list = view, refs.sidebar
	self.footer = Template.new(refs.accountFooter, VIEWS .. "components/SidebarAccount.etlua", ns, function() return resources end)
	return self
end

function Navigation:updateAccount(profile)
	self.footer:update({profile = profile, actions = {account = self.account}})
end

-- Selects the row of page `id`; a page the sidebar does not list selects none.
function Navigation:select(id)
	self.selected = id
	local selected
	for index, row in ipairs(self.rows) do
		-- A section header has no id either: no page is no row, not that one.
		if id and row.id == id then selected = index - 1 end
	end
	if self.list.documentView.selectedRow ~= (selected or -1) then self.list:selectRow(selected, false) end
end

return Navigation
