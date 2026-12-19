local ns = require("AppKit")
local xml = require("ui.xml")
local Model = require("data.model")

-- A window's sheets: a name to enter, a group to edit. A sheet keeps a
-- draft; Cancel discards it and the confirming button hands it on.
local Sheets = {}
Sheets.__index = Sheets

local VIEWS = "apps/youtube/views/sheets/"

-- `parent()` answers the window the sheets are presented on.
function Sheets.new(parent, resources, store)
	return setmetatable({parent = parent, resources = resources, store = store}, Sheets)
end

function Sheets:dismiss()
	if self.sheet then ns.dismiss(self.sheet) end
	self.sheet, self.refs, self.actions = nil, nil, nil
end

function Sheets:present(view, data, actions)
	self:dismiss()
	actions.cancel = actions.cancel or function() self:dismiss() end
	-- A sheet's action enters from outside the page: it runs with the
	-- window's store.
	for name, action in pairs(actions) do actions[name] = Model.bound(self.store, action) end
	data.resources, data.actions = self.resources, actions
	local sheet, refs = ns.presentSheet(function()
		return xml.renderFile(VIEWS .. view .. ".etlua", data, ns)
	end, {parent = self.parent(), presentationStyle = "formSheet"})
	self.sheet, self.refs, self.actions = sheet, refs, actions
end

-- `options` are the sheet's `title`, the `name` it starts with and the title
-- of the button that confirms; `done(name)` gets the trimmed name.
function Sheets:askName(options, done)
	local draft = options.name or ""
	self:present("Name", {title = options.title, name = draft, confirmTitle = options.confirm}, {
		editName = function(value) draft = value end,
		confirm = function()
			self:dismiss()
			done((draft:match("^%s*(.-)%s*$")))
		end,
	})
end

-- Edits `group` over `channels` (`{id, title}`), the subscribed channels it
-- may list; `done(name, channelIds)`.
function Sheets:editGroup(group, channels, done)
	local draft, members = group.name, {}
	for _, id in ipairs(group.channelIds) do members[id] = true end
	local actions = {
		editName = function(value) draft = value end,
		confirm = function()
			local ids = {}
			for _, channel in ipairs(channels) do
				if members[channel.id] then table.insert(ids, channel.id) end
			end
			self:dismiss()
			done((draft:match("^%s*(.-)%s*$")), ids)
		end,
	}
	for _, channel in ipairs(channels) do
		actions["membership-" .. channel.id] = function(value) members[channel.id] = value end
	end
	self:present("Management", {heading = "Edit Subscription Group", name = group.name, rows = channels, members = members}, actions)
end

return Sheets
