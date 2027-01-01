local xml = require("ui.xml")
local Template = require("ui.template")
local views = "apps/photos/views/"
local Screen = {}
Screen.__index = Screen

function Screen.home(app, host)
	local ns = app.ns
	return setmetatable({app = app, page = ns.navigationPages(app.navigation)[1],
		template = Template.new(host, views .. "pages/Dashboard.etlua", ns)}, Screen)
end

-- `name` is a view path under views/; `background` fills behind it.
function Screen.push(app, title, name, onClose, background)
	local ns = app.ns
	local self = setmetatable({app = app, onClose = onClose}, Screen)
	self.page = ns.pushScreen(app.navigation, title, function()
		local page, refs = xml.renderFile(views .. "layouts/Page.etlua", {
			title = title, background = background or "systemGroupedBackground",
			actions = {leave = function()
				self:dispose()
				ns.syncNavigation(app.navigation)
			end}
		}, ns)
		self.template = Template.new(refs.content, views .. name .. ".etlua", ns)
		return page
	end)
	table.insert(app.stack, self)
	return self
end

function Screen:dispose()
	if self.closed then return end
	self.closed = true
	if self.onClose then self.onClose() end
	self.template:dispose()
	if self.barScope then self.barScope:dispose() end
	local stack = self.app.stack
	for i, screen in ipairs(stack) do
		if screen == self then table.remove(stack, i) break end
	end
	local previous = stack[#stack]
	if previous and previous.resume then previous.resume() end
end

function Screen:close()
	if self.closed then return end
	local app = self.app
	self:dispose()
	app.ns.popToPage(app.navigation, app.stack[#app.stack].page)
end

function Screen:closeToRoot()
	self.app:popTo(self.app.home)
end

function Screen:previewHeight(fraction)
	return math.floor(self.app.ns.contentHeight(self.page) * fraction)
end

function Screen:update(data)
	if self.closed then return end
	if data.saving ~= nil or data.deleting ~= nil then
		self.app.ns.setPageBackButtonHidden(self.page, data.saving or data.deleting or false)
	end
	local _, refs = self.template:update(data)
	self.refs = refs
	return refs
end

function Screen:child(ref, name)
	return self.template:child(ref, views .. name .. ".etlua")
end

function Screen:scrollTo(scrollID, targetID)
	if self.refs[scrollID] then self.refs[scrollID]:scrollTo(targetID, true) end
end

function Screen:bar(title, items, actions)
	if self.closed then return end
	local ns = self.app.ns
	self.page.title = title or self.page.title
	if self.barScope then self.barScope:dispose() end
	self.barScope = ns.Scope.new()
	ns.Scope.withScope(self.barScope, function()
		local records = xml.toolbarFile(views .. "layouts/Toolbar.etlua", {items = items, actions = actions}, ns)
		ns.updatePageToolbar(self.page, records)
	end)
end

function Screen:toolbar(title, symbol, callback, label)
	local items = {}
	if symbol then
		items[1] = {id = "action", label = title or label, icon = title and "" or symbol}
	end
	self:bar(nil, items, {action = callback})
end

return Screen
