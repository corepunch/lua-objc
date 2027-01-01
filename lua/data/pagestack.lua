-- Pages of routes on an iPhone navigation stack. The root page is mounted in
-- the stack's first screen and others are pushed over it; each is drawn by the
-- generic page controller (lua/data/pagecontroller.lua), so a pushed page is a
-- request like any other. UIKit only: a Mac app shows pages beside a sidebar.
--
--   self.pages = PageStack.new({ns = ns, navigation = refs.navigation, host = refs.home,
--   	manifest = manifest, routes = routes, module = "apps.photos", viewsDir = "apps/photos/views/",
--   	services = services, store = store, resources = resources})
--
-- A page navigates through `self.app`, which is the app's services plus
--   push(id, params)   shows page `id` over this one; `params` join its
--                      manifest attributes in the new page's `self.params`
--   pop()              goes back one page
--   popTo(id)          goes back to the nearest page `id`
--   popToRoot()        goes back to the first page
--   refresh()          asks the page on top again: work finished later
--
-- Every push builds a new page from its route, so one route can be on the
-- stack twice, and what was chosen on a page is forgotten when it leaves. A
-- covered page keeps its views and its place and is not drawn; it is asked
-- again when it is uncovered. `activate` and `deactivate` run when a page
-- joins and leaves the stack, not when it is covered.
--
-- The navigation bar comes from the same answer as the view. A route may name
-- a template with one <Toolbar> in `toolbar`, rendered with the page's data
-- and replaced only when its description changes. `data` may also return
--   navigationTitle    the title, instead of the manifest's
--   gridTitle          {grid = ref, text, start, distance}: a shorter title
--                      that fades in as the heading of that grid scrolls away
--   busy               true hides the back button while work must not be left
-- The manifest's `background`, `tint`, `titleDisplayMode` and `hidesTabBar` of a
-- <Page> apply to the pushed screen.
--
-- The person can leave by swiping or by holding the back button, which drops
-- several pages and reports only the top one; `left` accounts for the rest.
--
-- An app may push screens of its own over the pages. When they are gone it
-- calls `uncovered()`.
local xml = require("ui.xml")
local PageController = require("data.pagecontroller")
local Routes = require("data.routes")

local PAGE = "lua/data/views/Page.etlua"

local PageStack = {}
PageStack.__index = PageStack

-- options: {ns, navigation, host, manifest, routes, viewsDir, module, services,
-- store, resources, backend, root}. `root` is the first page's id, the
-- manifest's startup page when omitted.
function PageStack.new(options)
	local self = setmetatable({options = options, ns = options.ns, navigation = options.navigation,
		entries = {}, leaving = {}}, PageStack)
	local services = options.services or {}
	self.app = setmetatable({
		push = function(id, params) return self:push(id, params) end,
		pop = function() self:pop() end,
		popTo = function(id) self:popTo(id) end,
		popToRoot = function() self:popToRoot() end,
		refresh = function() self:refresh() end,
	}, {__index = services, __newindex = services})
	local root = self:entry(options.root or options.manifest.startup)
	root.screen = self.ns.navigationPages(self.navigation)[1]
	self.ns.Scope.withScope(root.scope, root.controller.mount, root.controller, options.host)
	self.entries[1] = root
	self:present(root)
	return self
end

-- A page that is not on the stack yet: its request, its controller and the
-- scope that owns everything it creates. The scope is its own, not the
-- navigation's, which closes as soon as a pop starts: the page has to keep
-- its content until it has slid away.
function PageStack:entry(id, params)
	local options = self.options
	local declared = options.manifest.pages[id] or error("no page " .. tostring(id), 0)
	local route = Routes.find(options.routes, declared)
	local attrs = setmetatable({}, {__index = declared.attrs})
	for key, value in pairs(params or {}) do attrs[key] = value end
	local entry = {id = id, declared = declared, toolbar = route.toolbar, scope = self.ns.Scope.new()}
	entry.controller = PageController.new({page = declared, ns = self.ns, viewsDir = options.viewsDir,
		resources = options.resources, store = options.store, backend = options.backend,
		-- Built when mounted, with the page's store bound.
		request = function()
			entry.request = Routes.page(route, {id = id, attrs = attrs}, self.app, options.module)
			return entry.request
		end,
		presented = function(data)
			entry.data = data
			self:present(entry)
		end})
	return entry
end

function PageStack:push(id, params)
	local entry = self:entry(id, params)
	local ns, attrs = self.ns, entry.declared.attrs
	local ok, screen = pcall(ns.pushScreen, self.navigation, nil, function()
		return ns.Scope.withScope(entry.scope, function()
			local page, refs = xml.renderFile(PAGE, {title = attrs.navigationTitle or entry.declared.title, attrs = attrs,
				actions = {left = function() self:left(entry) end}}, ns)
			entry.controller:mount(refs and refs.content)
			return page
		end)
	end)
	if not ok then
		self:release(entry)
		error(screen, 0)
	end
	entry.screen = screen
	table.insert(self.entries, entry)
	self:present(entry)
	return entry.request
end

-- Gives the navigation bar what the last answer says, and only what changed:
-- replacing bar items restarts their animation and closes an open menu.
function PageStack:present(entry)
	local data, screen, ns = entry.data, entry.screen, self.ns
	if not screen or not data then return end
	local title = data.navigationTitle or entry.declared.attrs.navigationTitle or entry.declared.title
	if entry.title ~= title then
		entry.title = title
		screen.title = title
	end
	local compact = data.gridTitle
	local grid = compact and entry.controller.refs[compact.grid]
	if grid then
		local shown = entry.gridTitle
		if not shown or shown.view ~= grid or shown.title ~= title or shown.text ~= compact.text
			or shown.start ~= compact.start or shown.distance ~= compact.distance then
			entry.gridTitle = {view = grid, title = title, text = compact.text, start = compact.start, distance = compact.distance}
			ns.setGridTitle(grid, screen, compact.text, compact.start, compact.distance)
		end
	end
	local busy = data.busy == true
	if (entry.busy or false) ~= busy then
		entry.busy = busy
		ns.setPageBackButtonHidden(screen, busy)
	end
	if not entry.toolbar then return end
	local path = self.options.viewsDir .. entry.toolbar .. ".etlua"
	local source = xml.describeFile(path, data).source
	if entry.toolbarSource == source then return end
	-- Items outlive the answer they were made from, so each looks its action
	-- up when it is chosen.
	local actions = setmetatable({}, {__index = function(_, name)
		if not entry.controller.actions[name] then return nil end
		return function(...)
			local action = not entry.gone and entry.controller.actions[name]
			if action then return action(...) end
		end
	end})
	local shown = {}
	for key, value in pairs(data) do shown[key] = value end
	shown.actions = actions
	local scope = ns.Scope.new()
	local ok, err = pcall(ns.Scope.withScope, scope, function()
		ns.updatePageToolbar(screen, (xml.toolbarFile(path, shown, ns)))
	end)
	if not ok then
		scope:dispose()
		error(err, 0)
	end
	if entry.barScope then entry.barScope:dispose() end
	entry.barScope, entry.toolbarSource = scope, source
end

function PageStack:top() return self.entries[#self.entries] end

function PageStack:refresh()
	local top = self:top()
	if top then top.controller:update() end
end

-- The backend answered a write (`backend.changed`).
function PageStack:remoteChanged(message)
	local top = self:top()
	if top then top.controller:remoteChanged(message) end
end

function PageStack:pop() self:popToIndex(#self.entries - 1) end
function PageStack:popToRoot() self:popToIndex(1) end

function PageStack:popTo(id)
	for index = #self.entries, 1, -1 do
		if self.entries[index].id == id then return self:popToIndex(index) end
	end
	error("page " .. tostring(id) .. " is not on the stack", 0)
end

-- The page that slides away keeps its content until UIKit says it is gone;
-- those between it and the target were never visible and go at once.
function PageStack:popToIndex(index)
	if index < 1 or index >= #self.entries then return end
	self:settle()
	table.insert(self.leaving, table.remove(self.entries))
	while #self.entries > index do self:release(table.remove(self.entries)) end
	self.ns.popToPage(self.navigation, self:top().screen)
	self:refresh()
end

-- UIKit finished taking `entry` off the stack.
function PageStack:left(entry)
	if entry.gone then return end
	for index, other in ipairs(self.leaving) do
		if other == entry then
			table.remove(self.leaving, index)
			return self:release(entry)
		end
	end
	-- The person went back. Holding the back button can drop the pages
	-- below this one too, and nothing reports those.
	local index
	for position, other in ipairs(self.entries) do if other == entry then index = position end end
	if not index then return end
	self:release(table.remove(self.entries, index))
	local depth = #self.ns.navigationPages(self.navigation)
	while #self.entries > depth and index > 2 do
		index = index - 1
		self:release(table.remove(self.entries, index))
	end
	self.ns.syncNavigation(self.navigation)
	self:refresh()
end

-- The app's own screens over the pages are gone. Holding their back button can
-- have dropped pages too.
function PageStack:uncovered()
	local depth = math.max(1, #self.ns.navigationPages(self.navigation))
	while #self.entries > depth do self:release(table.remove(self.entries)) end
	self:refresh()
end

-- Releases pages whose pop was never reported: the stack was off screen.
function PageStack:settle()
	while #self.leaving > 0 do self:release(table.remove(self.leaving)) end
end

function PageStack:release(entry)
	if entry.gone then return end
	entry.gone = true
	if entry.request then entry.controller:dispose() end
	if entry.barScope then entry.barScope:dispose() end
	entry.scope:dispose()
end

function PageStack:dispose()
	self:settle()
	while #self.entries > 0 do self:release(table.remove(self.entries)) end
end

return PageStack
